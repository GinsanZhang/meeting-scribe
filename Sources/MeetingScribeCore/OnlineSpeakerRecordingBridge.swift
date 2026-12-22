import Foundation

public protocol OnlineSpeakerConnectionFactory: Sendable {
    func prepare() async throws
    func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection
}

/// Minimal streaming surface shared by providers (Tencent, Qwen). One
/// connection carries one audio source for the whole meeting.
public protocol OnlineTranscriptConnection: Sendable {
    func isStreamFinished() async -> Bool
    func start() async throws
    func send(samples: [Float]) async throws
    func receiveChanges() async throws -> [OnlineSpeakerStream.Sentence]
    func finishSending() async throws
    func close() async
}

public extension OnlineSpeakerConnectionFactory {
    func prepare() async throws {}
}

public protocol OnlineSpeakerPacing: Sendable {
    func waitBeforeSending(sampleCount: Int) async throws
}

public actor RealtimeSpeakerPacer: OnlineSpeakerPacing {
    private let clock = ContinuousClock()
    private var nextAllowed: ContinuousClock.Instant?
    public init() {}
    public func waitBeforeSending(sampleCount: Int) async throws {
        if let nextAllowed { try await clock.sleep(until: nextAllowed, tolerance: .milliseconds(2)) }
        try Task.checkCancellation()
        nextAllowed = clock.now.advanced(by: .seconds(Double(sampleCount) / 16_000))
    }
}

/// Bridges one already-persisted audio source to one online recognition stream.
/// Capture owns audio persistence and must enqueue packets only after saving them.
public enum OnlineSpeakerRecordingBridge {
    public enum BridgeError: Error, Equatable { case wrongSource, discontinuousAudio }
    private enum Completion: Sendable { case sending, receiving }

    public static func run(connection: any OnlineTranscriptConnection, session: RecordingSession, source: AudioSource,
                           start: TimeInterval, packets: AsyncStream<AudioPacket>,
                           pacer: any OnlineSpeakerPacing = RealtimeSpeakerPacer()) async throws {
        try await withTaskCancellationHandler {
            try await runConnected(connection: connection, session: session, source: source, start: start, packets: packets, pacer: pacer)
        } onCancel: {
            Task { await connection.close() }
        }
    }

    private static func runConnected(connection: any OnlineTranscriptConnection, session: RecordingSession, source: AudioSource,
                                     start: TimeInterval, packets: AsyncStream<AudioPacket>, pacer: any OnlineSpeakerPacing) async throws {
        try Task.checkCancellation()
        let track = try await session.beginStreamingTranscript(source: source, at: start)
        defer { Task { await session.endStreamingTranscript(track) } }
        try Task.checkCancellation()
        try await connection.start()
        try await withThrowingTaskGroup(of: Completion.self) { group in
            group.addTask {
                var expectedStart = start
                for await packet in packets {
                    try Task.checkCancellation()
                    guard packet.source == source else { throw BridgeError.wrongSource }
                    guard packet.start.isFinite, abs(packet.start - expectedStart) <= 0.001 else { throw BridgeError.discontinuousAudio }
                    for offset in stride(from: 0, to: packet.samples.count, by: 3_200) {
                        let end = min(offset + 3_200, packet.samples.count)
                        try await pacer.waitBeforeSending(sampleCount: end - offset)
                        try await connection.send(samples: Array(packet.samples[offset..<end]))
                    }
                    expectedStart = packet.start + Double(packet.samples.count) / 16_000
                }
                try await connection.finishSending()
                return .sending
            }
            group.addTask {
                while true {
                    let result = try await connection.receiveChanges()
                    if !result.isEmpty { try await session.applyStreamingTranscript(result, for: track) }
                    if await connection.isStreamFinished() { return .receiving }
                }
            }
            do {
                while try await group.next() != nil {}
            } catch {
                group.cancelAll()
                await connection.close()
                throw error
            }
        }
    }
}
