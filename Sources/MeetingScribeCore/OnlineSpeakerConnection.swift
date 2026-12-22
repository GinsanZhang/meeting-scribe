import Foundation

public enum OnlineSpeakerSocketMessage: Equatable, Sendable {
    case binary(Data)
    case text(String)
}

public protocol OnlineSpeakerSocket: Sendable {
    func connect() async throws
    func send(_ message: OnlineSpeakerSocketMessage) async throws
    func receive() async throws -> String
    func close() async
}

/// Network transport stays dormant until connect() is called by an explicitly
/// configured recording session. Signed URLs must not be logged.
public actor URLSessionSpeakerSocket: OnlineSpeakerSocket {
    private let url: URL
    private let headers: [String: String]
    private var task: URLSessionWebSocketTask?
    public init(url: URL, headers: [String: String] = [:]) {
        self.url = url
        self.headers = headers
    }
    public func connect() async throws {
        guard task == nil else { throw OnlineSpeakerConnection.ConnectionError.invalidState }
        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let socket = URLSession.shared.webSocketTask(with: request)
        task = socket
        socket.resume()
    }
    public func send(_ message: OnlineSpeakerSocketMessage) async throws {
        guard let task else { throw OnlineSpeakerConnection.ConnectionError.invalidState }
        switch message {
        case .binary(let data): try await task.send(.data(data))
        case .text(let text): try await task.send(.string(text))
        }
    }
    public func receive() async throws -> String {
        guard let task else { throw OnlineSpeakerConnection.ConnectionError.invalidState }
        guard case .string(let text) = try await task.receive() else { throw OnlineSpeakerStream.StreamError.invalidResponse }
        return text
    }
    public func close() async {
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }
}

/// One connection corresponds to one source and one provider voice ID.
public actor OnlineSpeakerConnection {
    public enum ConnectionError: Error, Equatable { case invalidState, invalidAudio, endedBeforeAudioFinished }
    private enum State { case idle, connecting, sending, finishing, finished, closed }
    private let socket: any OnlineSpeakerSocket
    private var stream: OnlineSpeakerStream
    private var state: State = .idle
    public var isFinished: Bool { state == .finished }
    public var sentences: [OnlineSpeakerStream.Sentence] { stream.sentences }

    public init(socket: any OnlineSpeakerSocket, voiceID: String) {
        self.socket = socket
        self.stream = OnlineSpeakerStream(expectedVoiceID: voiceID)
    }

    public func start() async throws {
        try Task.checkCancellation()
        guard state == .idle else { throw ConnectionError.invalidState }
        state = .connecting
        do {
            try await socket.connect()
            let handshake = try await socket.receive()
            try stream.receive(Data(handshake.utf8))
            guard !stream.isFinished else { throw ConnectionError.endedBeforeAudioFinished }
            guard state == .connecting else { throw ConnectionError.invalidState }
            state = .sending
        } catch {
            state = .closed
            await socket.close()
            throw error
        }
    }

    public func send(samples: [Float]) async throws {
        guard state == .sending else { throw ConnectionError.invalidState }
        guard samples.allSatisfy(\.isFinite) else { throw ConnectionError.invalidAudio }
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clipped = max(-1, min(1, sample))
            let value = Int16(max(-32768, min(32767, Int((clipped * 32768).rounded()))))
            let bits = UInt16(bitPattern: value)
            data.append(UInt8(truncatingIfNeeded: bits))
            data.append(UInt8(truncatingIfNeeded: bits >> 8))
        }
        do { try await socket.send(.binary(data)) }
        catch { state = .closed; await socket.close(); throw error }
    }

    public func receive() async throws -> [OnlineSpeakerStream.Sentence] {
        try await readMessage()
        return stream.sentences
    }

    public func receiveChanges() async throws -> [OnlineSpeakerStream.Sentence] {
        try await readMessage()
        return stream.changedSentences
    }

    private func readMessage() async throws {
        guard state == .sending || state == .finishing else { throw ConnectionError.invalidState }
        let message: String
        do {
            message = try await socket.receive()
            guard state == .sending || state == .finishing else { throw ConnectionError.invalidState }
            try stream.receive(Data(message.utf8))
        } catch {
            state = .closed
            await socket.close()
            throw error
        }
        if stream.isFinished {
            guard state == .finishing else {
                state = .closed
                await socket.close()
                throw ConnectionError.endedBeforeAudioFinished
            }
            state = .finished
            await socket.close()
        }
    }

    public func finishSending() async throws {
        guard state == .sending else { throw ConnectionError.invalidState }
        state = .finishing
        do { try await socket.send(.text(#"{"type":"end"}"#)) }
        catch { state = .closed; await socket.close(); throw error }
    }

    public func close() async { state = .closed; await socket.close() }
}


extension OnlineSpeakerConnection: OnlineTranscriptConnection {
    public func isStreamFinished() -> Bool { isFinished }
}
