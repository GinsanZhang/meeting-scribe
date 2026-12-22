import Foundation

private final class StreamCompletionRace: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Bool?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var tasks: [Task<Void, Never>] = []

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        let ready = lock.withLock { () -> Bool? in
            if let result { return result }
            self.continuation = continuation
            return nil
        }
        if let ready { continuation.resume(returning: ready) }
    }

    func add(_ task: Task<Void, Never>) {
        let finished = lock.withLock { () -> Bool in
            if result != nil { return true }
            tasks.append(task)
            return false
        }
        if finished { task.cancel() }
    }

    func finish(_ value: Bool) {
        let pending = lock.withLock { () -> (CheckedContinuation<Bool, Never>?, [Task<Void, Never>])? in
            guard result == nil else { return nil }
            result = value
            let pending = (continuation, tasks)
            continuation = nil
            tasks = []
            return pending
        }
        guard let pending else { return }
        pending.1.forEach { $0.cancel() }
        pending.0?.resume(returning: value)
    }
}

public struct StreamingTranscriptDraft: Identifiable, Equatable, Sendable {
    public let id: String
    public let source: AudioSource
    public let start: TimeInterval
    public let text: String
}

public struct AudioPacket: Sendable {
    public let samples: [Float]
    public let source: AudioSource
    public let start: TimeInterval

    public init(samples: [Float], source: AudioSource, start: TimeInterval) {
        self.samples = samples
        self.source = source
        self.start = start
    }
}

public struct RecognizedSpeech: Sendable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    public let words: [RecognizedWord]

    public init(text: String, start: TimeInterval, end: TimeInterval, words: [RecognizedWord] = []) {
        self.text = text
        self.start = start
        self.end = end
        self.words = words
    }
}

public struct RecognizedWord: Sendable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    public init(text: String, start: TimeInterval, end: TimeInterval) { self.text = text; self.start = start; self.end = end }
}

/// External system boundary: the microphone and system-audio source.
public protocol AudioCapturing: Sendable {
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error>
    func stop() async
    func sourceEvents() async -> AsyncStream<CaptureSourceEvent>
    func retrySource(_ source: AudioSource) async throws
    func recordingOrigin() async -> Date?
}

public extension AudioCapturing {
    func sourceEvents() async -> AsyncStream<CaptureSourceEvent> { AsyncStream { $0.finish() } }
    func retrySource(_ source: AudioSource) async throws { throw WorkspaceError.invalidTransition }
    func recordingOrigin() async -> Date? { nil }
}

public enum CaptureSourceEvent: Sendable {
    case interrupted(source: AudioSource, at: TimeInterval, message: String)
    case resumed(source: AudioSource, at: TimeInterval)
}

public struct CaptureSourceIssue: Identifiable, Codable, Sendable {
    public let id: UUID
    public let source: AudioSource
    public let start: TimeInterval
    public var end: TimeInterval?
    public let message: String
}

public enum MeetingProcessingKind: String, Codable, Sendable {
    case transcription, speakerIdentification
}

public struct MeetingProcessingIssue: Identifiable, Codable, Sendable {
    public let id: UUID
    public let kind: MeetingProcessingKind
    public let source: AudioSource
    public let start: TimeInterval
    public let end: TimeInterval
    public let message: String

    public init(id: UUID, kind: MeetingProcessingKind, source: AudioSource, start: TimeInterval, end: TimeInterval, message: String) {
        self.id = id; self.kind = kind; self.source = source; self.start = start; self.end = end; self.message = message
    }
}

/// External model boundary; production and test engines return the same domain results.
public protocol SpeechRecognizing: Sendable {
    var contextLookback: TimeInterval { get async }
    var requiresNonOverlappingWindows: Bool { get async }
    func prepare() async throws
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech]
}

public extension SpeechRecognizing {
    var contextLookback: TimeInterval { get async { 0 } }
    var requiresNonOverlappingWindows: Bool { get async { false } }
}

public enum RecordingSaveState: Equatable, Sendable {
    case unsaved, saving, saved, failed(String)
}

/// The externally visible preparation checkpoint shown before recording starts.
public enum RecordingPreparationStage: String, Equatable, Sendable {
    case idle
    case transcriptionModel
    case speakerModel
    case audioSources
    case ready
    case failed
    case cancelled
}

public actor RecordingSession {
    private struct Window: Sendable {
        let source: AudioSource
        let startFrame: Int
        let endFrame: Int
        var start: TimeInterval { Double(startFrame) / 16_000 }
        var end: TimeInterval { Double(endFrame) / 16_000 }
    }

    private struct TrackProgress {
        var endFrame = 0
        var nextFrame = 0
        var scheduledEnd = 0
    }

    private var workspace: MeetingWorkspace
    private let capture: any AudioCapturing
    private let recognizer: any SpeechRecognizing
    private let glossary: TranscriptionGlossary
    private var windowStepFrames = 80_000
    private let archive: MeetingArchive
    private let speakerAnalyzer: (any SpeakerAnalyzing)?
    private let speakerStreamFactory: (any OnlineSpeakerConnectionFactory)?
    private let speechSeparator: (any SpeechSeparating)?
    private let streamBufferPacketLimit: Int
    private let streamCompletionTimeout: TimeInterval
    private struct StreamWorker {
        let start: TimeInterval
        let input: AsyncStream<AudioPacket>.Continuation
        let task: Task<Bool, Never>
    }
    private var streamWorkers: [AudioSource: StreamWorker] = [:]
    private var speakerTracker = MeetingSpeakerTracker()
    private var voiceObservations: [UUID: VoiceObservation] = [:]
    private struct StreamingTrack {
        let source: AudioSource
        let start: TimeInterval
        var integrator: StreamingTranscriptIntegrator
        var drafts: [Int: StreamingTranscriptDraft] = [:]
    }
    private var streamingTracks: [UUID: StreamingTrack] = [:]
    private var captureTask: Task<Void, Never>?
    private var sourceEventTask: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var tracks: [AudioSource: TrackProgress] = [:]
    private var segmenters: [AudioSource: SilenceEndpointSegmenter] = [:]
    private var lookbackFrames = 0
    private var isStarting = false
    private var cancelled = false
    private var observers: [UUID: AsyncStream<MeetingRecord>.Continuation] = [:]
    private var meters: [UUID: AsyncStream<[AudioSource: Float]>.Continuation] = [:]
    private var draftObservers: [UUID: AsyncStream<[StreamingTranscriptDraft]>.Continuation] = [:]
    private var inputLevels: [AudioSource: Float] = [:]
    private var savedRevision = -1
    private var savingOperations = 0
    private var saveFailure: (revision: Int, message: String)?
    public private(set) var errorMessage: String?
    public private(set) var preparationStage: RecordingPreparationStage = .idle

    public var saveState: RecordingSaveState {
        if savedRevision >= (workspace.record.revision ?? 0) { return .saved }
        if savingOperations > 0 { return .saving }
        if let saveFailure { return .failed(saveFailure.message) }
        return .unsaved
    }

    public func retrySaving() async throws {
        try await persistCurrent()
        publish(finish: [.review, .archived, .cancelled, .failed].contains(workspace.record.phase))
    }

    public var record: MeetingRecord { workspace.record }
    public var streamingDrafts: [StreamingTranscriptDraft] {
        streamingTracks.values.flatMap { $0.drafts.values }.sorted {
            $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start
        }
    }
    public func voiceObservation(for utteranceID: UUID) -> VoiceObservation? { voiceObservations[utteranceID] }

    /// Registers one connection's stream-local labels. Audio is still saved by
    /// captureAudio before a caller can attach transcript results to it.
    public func beginStreamingTranscript(source: AudioSource, at start: TimeInterval) throws -> UUID {
        guard [.recording, .finishing].contains(workspace.record.phase), start.isFinite, start >= 0 else { throw WorkspaceError.invalidTransition }
        let id = UUID()
        streamingTracks[id] = StreamingTrack(source: source, start: start,
            integrator: StreamingTranscriptIntegrator(source: source, streamStart: start, mode: workspace.record.mode))
        return id
    }

    public func applyStreamingTranscript(_ sentences: [OnlineSpeakerStream.Sentence], for id: UUID) async throws {
        guard [.recording, .finishing].contains(workspace.record.phase), var track = streamingTracks[id] else {
            throw WorkspaceError.invalidTransition
        }
        let audioEnd = Double(tracks[track.source]?.endFrame ?? 0) / 16_000
        guard sentences.filter(\.isFinal).allSatisfy({ track.start + $0.end <= audioEnd + 0.001 }) else {
            throw WorkspaceError.invalidUtterance
        }
        try track.integrator.apply(sentences, to: &workspace)
        for sentence in sentences {
            if sentence.isFinal || sentence.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                track.drafts[sentence.id] = nil
            } else {
                track.drafts[sentence.id] = StreamingTranscriptDraft(id: "\(id.uuidString)-\(sentence.id)", source: track.source,
                    start: track.start + sentence.start, text: sentence.text)
            }
        }
        streamingTracks[id] = track
        draftObservers.values.forEach { $0.yield(streamingDrafts) }
        if sentences.contains(where: \.isFinal) {
            try await persistCurrent()
            publish()
        }
    }

    public func streamingDraftUpdates() -> AsyncStream<[StreamingTranscriptDraft]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<[StreamingTranscriptDraft]>.makeStream(bufferingPolicy: .bufferingNewest(2))
        continuation.yield(streamingDrafts)
        if [.review, .archived, .cancelled, .failed].contains(workspace.record.phase) { continuation.finish() }
        else {
            draftObservers[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in Task { await self?.removeDraftObserver(id) } }
        }
        return stream
    }

    public func endStreamingTranscript(_ id: UUID) {
        guard streamingTracks.removeValue(forKey: id) != nil else { return }
        draftObservers.values.forEach { $0.yield(streamingDrafts) }
    }

    public func meterUpdates() -> AsyncStream<[AudioSource: Float]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<[AudioSource: Float]>.makeStream(bufferingPolicy: .bufferingNewest(4))
        continuation.yield(inputLevels)
        if [.review, .archived, .cancelled, .failed].contains(workspace.record.phase) { continuation.finish() }
        else {
            meters[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in Task { await self?.removeMeter(id) } }
        }
        return stream
    }

    public func retrySource(_ source: AudioSource) async throws {
        guard workspace.record.phase == .recording else { throw WorkspaceError.invalidTransition }
        try await capture.retrySource(source)
    }

    public func updates() -> AsyncStream<MeetingRecord> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<MeetingRecord>.makeStream(bufferingPolicy: .bufferingNewest(16))
        continuation.yield(workspace.record)
        if [.review, .archived, .cancelled, .failed].contains(workspace.record.phase), saveState == .saved || workspace.record.startedAt == nil {
            continuation.finish()
        } else {
            observers[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.removeObserver(id) }
            }
        }
        return stream
    }

    public init(title: String, mode: MeetingMode, capture: any AudioCapturing, recognizer: any SpeechRecognizing, archive: MeetingArchive, speakerAnalyzer: (any SpeakerAnalyzing)? = nil, recordingSettings: MeetingRecordingSettings? = nil, speakerStreamFactory: (any OnlineSpeakerConnectionFactory)? = nil, streamBufferPacketLimit: Int = 128, streamCompletionTimeout: TimeInterval = 30, glossary: TranscriptionGlossary = .empty, speechSeparator: (any SpeechSeparating)? = nil, background: String? = nil, goals: String? = nil) {
        workspace = MeetingWorkspace(title: title, mode: mode, recordingSettings: recordingSettings,
                                     background: background, goals: goals)
        self.capture = capture
        self.recognizer = recognizer
        self.glossary = glossary
        self.archive = archive
        self.speakerAnalyzer = speakerAnalyzer
        self.speakerStreamFactory = speakerStreamFactory
        self.speechSeparator = speechSeparator
        self.streamBufferPacketLimit = max(1, min(1024, streamBufferPacketLimit))
        self.streamCompletionTimeout = streamCompletionTimeout.isFinite && streamCompletionTimeout > 0 ? min(streamCompletionTimeout, 300) : 30
    }

    public func start() async throws {
        guard !isStarting, workspace.record.phase == .preparing else { throw WorkspaceError.invalidTransition }
        isStarting = true
        defer { isStarting = false }
        do {
            try workspace.beginPreparation()
            preparationStage = .transcriptionModel
            publish()
            if let speakerStreamFactory { try await speakerStreamFactory.prepare() }
            else { try await recognizer.prepare() }
            let lookback = await recognizer.contextLookback
            lookbackFrames = lookback.isFinite ? Int(min(24, max(0, lookback)) * 16_000) : 0
            windowStepFrames = await recognizer.requiresNonOverlappingWindows ? 96_000 : 80_000
            if workspace.record.mode == .inPerson && speakerStreamFactory == nil {
                preparationStage = .speakerModel
                publish()
                try await speakerAnalyzer?.prepare()
            }
            try Task.checkCancellation()
            guard !cancelled else { throw CancellationError() }
            try await persistCurrent()
            guard !cancelled else { throw CancellationError() }
            preparationStage = .audioSources
            publish()
            let events = await capture.sourceEvents()
            let stream = try await capture.start(mode: workspace.record.mode)
            let origin = await capture.recordingOrigin() ?? Date()
            if cancelled { throw CancellationError() }
            try workspace.start(at: origin)
            preparationStage = .ready
            try await persistCurrent()
            publish()
            sourceEventTask = Task {
                for await event in events {
                    workspace.sourceChanged(event)
                    if case .interrupted(let source, _, _) = event { inputLevels[source] = 0; meters.values.forEach { $0.yield(inputLevels) } }
                    await saveProgress()
                    publish()
                }
            }
            let (jobs, continuation) = AsyncStream<Window>.makeStream()
            task = Task { await transcribe(jobs) }
            captureTask = Task { await captureAudio(stream, into: continuation) }
        } catch {
            await capture.stop()
            if cancelled || error is CancellationError {
                preparationStage = .cancelled
                try? workspace.cancel(at: Date())
            } else {
                preparationStage = .failed
                let message = RecordingFailureMessage.userFacing(error.localizedDescription)
                errorMessage = message
                workspace.fail(message, at: Date())
            }
            await saveProgress()
            publish(finish: true)
            finishMeters()
            if cancelled { throw CancellationError() }
            throw error
        }
    }

    public func cancel() async {
        if task != nil { _ = await stop(); return }
        cancelled = true
        preparationStage = .cancelled
        try? workspace.cancel(at: Date())
        publish(finish: true)
        finishMeters()
        await capture.stop()
        if workspace.record.startedAt != nil || savedRevision >= 0 { await saveProgress() }
        publish(finish: true)
    }

    public func stopCapture() async {
        if isStarting { await cancel(); return }
        if workspace.record.phase == .recording { try? workspace.requestStop(at: Date()); publish() }
        await capture.stop()
        await captureTask?.value
    }

    public func stop() async -> MeetingRecord {
        await stopCapture()
        await task?.value
        await sourceEventTask?.value
        return workspace.record
    }

    /// Flush capture and metadata before process exit without waiting for an in-flight model.
    /// A finishing draft is deliberately recoverable; it does not claim transcription is complete.
    public func prepareForTermination() async throws -> MeetingRecord {
        await stopCapture()
        try await persistCurrent()
        return workspace.record
    }

    private func captureAudio(_ stream: AsyncThrowingStream<AudioPacket, Error>, into jobs: AsyncStream<Window>.Continuation) async {
        do {
            for try await packet in stream {
                try await archive.appendAudio(packet.samples, source: packet.source, at: packet.start, to: workspace.record.id)
                if !packet.samples.isEmpty, let previous = tracks[packet.source] {
                    let startFrame = Int((packet.start * 16_000).rounded())
                    if startFrame > previous.endFrame + 4_000 {
                        workspace.captureGap(source: packet.source, start: Double(previous.endFrame) / 16_000,
                                             end: Double(startFrame) / 16_000)
                        publish()
                    }
                }
                if !packet.samples.isEmpty {
                    inputLevels[packet.source] = Float(sqrt(packet.samples.reduce(Double(0)) { $0 + Double($1) * Double($1) } / Double(packet.samples.count)))
                    meters.values.forEach { $0.yield(inputLevels) }
                }
                var progress = tracks[packet.source] ?? TrackProgress()
                let packetStartFrame = Int((packet.start * 16_000).rounded())
                progress.endFrame = max(progress.endFrame, packetStartFrame + packet.samples.count)
                if let factory = speakerStreamFactory {
                    tracks[packet.source] = progress
                    if streamWorkers[packet.source] == nil {
                        let (input, continuation) = AsyncStream<AudioPacket>.makeStream(bufferingPolicy: .bufferingOldest(streamBufferPacketLimit))
                        let source = packet.source
                        let start = packet.start
                        let worker = Task { [self] in
                            defer { continuation.finish() }
                            do {
                                try Task.checkCancellation()
                                let connection = try await factory.makeConnection(for: source)
                                try await OnlineSpeakerRecordingBridge.run(connection: connection, session: self, source: source, start: start, packets: input)
                                return true
                            } catch {
                                reportStreamingFailure(source: source)
                                return false
                            }
                        }
                        streamWorkers[source] = StreamWorker(start: start, input: continuation, task: worker)
                    }
                    if let worker = streamWorkers[packet.source], case .dropped = worker.input.yield(packet) {
                        worker.input.finish()
                        worker.task.cancel()
                    }
                    continue
                }
                if windowStepFrames == 96_000 {
                    var segmenter = segmenters[packet.source] ?? Self.makeSegmenter(separating: speechSeparator != nil)
                    let windows = segmenter.append(packet.samples, atFrame: packetStartFrame)
                    segmenters[packet.source] = segmenter
                    for window in windows {
                        jobs.yield(Window(source: packet.source, startFrame: window.lowerBound, endFrame: window.upperBound))
                        progress.scheduledEnd = window.upperBound
                    }
                } else {
                    while progress.nextFrame + 96_000 <= progress.endFrame {
                        let endFrame = progress.nextFrame + 96_000
                        jobs.yield(Window(source: packet.source, startFrame: max(0, progress.nextFrame - lookbackFrames), endFrame: endFrame))
                        progress.scheduledEnd = endFrame
                        progress.nextFrame += windowStepFrames
                    }
                }
                tracks[packet.source] = progress
            }
        } catch {
            errorMessage = error.localizedDescription
            workspace.recordingInterrupted(error.localizedDescription)
            await capture.stop()
        }
        for worker in streamWorkers.values { worker.input.finish() }
        if workspace.record.phase == .recording { try? workspace.requestStop(at: Date()) }
        finishMeters()
        publish()
        await saveProgress()
        for source in [AudioSource.microphone, .system] where speakerStreamFactory == nil {
            guard var progress = tracks[source] else { continue }
            if windowStepFrames == 96_000 {
                if var segmenter = segmenters[source], let tail = segmenter.finish() {
                    segmenters[source] = segmenter
                    jobs.yield(Window(source: source, startFrame: tail.lowerBound, endFrame: tail.upperBound))
                    progress.scheduledEnd = tail.upperBound
                    tracks[source] = progress
                }
            } else if progress.endFrame > progress.scheduledEnd {
                jobs.yield(Window(source: source, startFrame: max(0, progress.nextFrame - lookbackFrames), endFrame: progress.endFrame))
            }
        }
        jobs.finish()
    }

    private func transcribe(_ jobs: AsyncStream<Window>) async {
        var processedEnds: [AudioSource: Int] = [:]
        for await scheduled in jobs {
            var window = scheduled
            if lookbackFrames > 0 {
                let processed = processedEnds[scheduled.source] ?? 0
                guard scheduled.endFrame > processed else { continue }
                if let available = tracks[scheduled.source]?.endFrame, available > scheduled.endFrame {
                    let end = min(available, max(scheduled.endFrame, processed + max(80_000, lookbackFrames)))
                    window = Window(source: scheduled.source, startFrame: max(0, end - 96_000 - lookbackFrames), endFrame: end)
                }
                processedEnds[scheduled.source] = window.endFrame
            }
            do {
                let clip = Utterance(text: "", start: window.start, end: window.end, source: window.source, speaker: .unknown)
                var samples = try await archive.audioSamples(for: clip, in: workspace.record.id)
                guard samples.contains(where: { abs($0) > 0.000_01 }) else { continue }
                var activities: [SpeakerActivity] = []
                var identities: [Int: SpeakerIdentity] = [:]
                let translations: [(RecognizedSpeech, SpeakerIdentity)]
                if let speechSeparator, workspace.record.mode == .inPerson,
                   let separated = await separatedTranslations(samples: samples, window: window, separator: speechSeparator) {
                    // The mixture is replaced by per-voice recognition results;
                    // voiceprint clustering is skipped for provisional separated labels.
                    translations = separated
                } else {
                    if samples.count < 96_000 { samples += [Float](repeating: 0, count: 96_000 - samples.count) }
                    let results = try await recognizer.recognize(samples)
                    if workspace.record.mode == .inPerson, let speakerAnalyzer {
                        do { activities = try await speakerAnalyzer.analyze(samples) }
                        catch {
                            let message = "说话人识别暂不可用，文字和原音继续保存：\(error.localizedDescription)"
                            errorMessage = message
                            workspace.processingFailed(MeetingProcessingIssue(id: UUID(), kind: .speakerIdentification, source: window.source, start: window.start, end: window.end, message: message))
                        }
                    }
                    identities = speakerTracker.identify(activities)
                    translations = identifiedSpeech(results, activities: activities, identities: identities)
                }
                let voiceModelID = await speakerAnalyzer?.modelID ?? ""
                let earlierSpeech = workspace.record.utterances
                let retainedBoundary = earlierSpeech.filter {
                    $0.source == window.source && $0.start < window.start && $0.end > window.start
                }.map(\.end).max() ?? window.start
                var revisedIDs = Set<UUID>()
                for (recognized, speaker) in translations {
                    var result = recognized
                    if lookbackFrames > 0, result.start + window.start < retainedBoundary {
                        if result.end + window.start <= retainedBoundary { continue }
                        let words = result.words.filter { $0.start + window.start >= retainedBoundary - 0.025 }
                        guard let first = words.first, let last = words.last else {
                            workspace.processingFailed(MeetingProcessingIssue(id: UUID(), kind: .transcription, source: window.source,
                                start: retainedBoundary, end: min(window.end, result.end + window.start), message: "缺少可用的字词时间，部分边界文字未合并；请回听原音核对。"))
                            continue
                        }
                        result = RecognizedSpeech(text: words.map(\.text).joined(), start: first.start, end: last.end, words: words)
                    }
                    let start = max(0, result.start) + window.start
                    let end = min(window.end, result.end + window.start)
                    let text = glossary.correcting(result.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    guard end > start, !text.isEmpty else { continue }
                    let previous = lookbackFrames > 0 ? earlierSpeech.filter {
                        guard $0.source == window.source, !revisedIDs.contains($0.id), $0.start >= window.start - 0.05,
                              workspace.record.mode == .online || $0.speaker.id == speaker.id else { return false }
                        let overlap = min($0.end, end) - max($0.start, start)
                        return overlap > 0 && overlap >= min($0.end - $0.start, end - start) * 0.5
                    }.sorted {
                        let lhs = min($0.end, end) - max($0.start, start)
                        let rhs = min($1.end, end) - max($1.start, start)
                        return lhs == rhs ? $0.start < $1.start : lhs > rhs
                    }.first : nil
                    let duplicate = workspace.record.utterances.contains {
                        $0.source == window.source && $0.text == text && min($0.end, end) > max($0.start, start)
                        && (workspace.record.mode == .online || $0.speaker.id == speaker.id)
                    }
                    guard previous != nil || !duplicate else { continue }
                    let utterance = Utterance(
                        id: previous?.id ?? UUID(), text: text, start: start, end: end,
                        source: window.source,
                        speaker: workspace.record.mode == .online ? (window.source == .microphone ? .you : .remote) : speaker
                    )
                    try workspace.append(utterance)
                    revisedIDs.insert(utterance.id)
                    if workspace.record.mode == .inPerson,
                       let activity = activities.first(where: { identities[$0.localID] == speaker }), let embedding = activity.embedding {
                        let from = max(0, min(samples.count, Int(max(0, result.start) * 16_000)))
                        let to = max(from, min(samples.count, Int(max(0, min(window.end - window.start, result.end)) * 16_000)))
                        let audio = samples[from..<to]
                        if !audio.isEmpty {
                            let rms = Float(sqrt(audio.reduce(Double(0)) { $0 + Double($1) * Double($1) } / Double(audio.count)))
                            let overlap = activities.contains { $0.localID != activity.localID && min(result.end, $0.end) > max(result.start, $0.start) }
                            voiceObservations[utterance.id] = VoiceObservation(embedding: embedding, modelID: voiceModelID, duration: end - start, rms: rms, hasOverlap: overlap, clippedFraction: Float(audio.filter { abs($0) >= 0.98 }.count) / Float(audio.count))
                        }
                    }
                }
                if lookbackFrames > 0 {
                    let retired = Set(earlierSpeech.filter {
                        $0.source == window.source && $0.start >= window.start && $0.end <= window.end && !revisedIDs.contains($0.id)
                    }.map(\.id))
                    try workspace.retireSpeech(retired)
                }
                await saveProgress()
            } catch {
                errorMessage = error.localizedDescription
                workspace.processingFailed(MeetingProcessingIssue(id: UUID(), kind: .transcription, source: window.source, start: window.start, end: window.end, message: "此段未能完成转录：\(error.localizedDescription)"))
                await saveProgress()
            }
            publish()
        }
        let workers = streamWorkers.map { (source: $0.key, start: $0.value.start, task: $0.value.task) }
        let timeout = streamCompletionTimeout
        let outcomes = await withTaskGroup(of: (AudioSource, TimeInterval, Bool).self) { group in
            for worker in workers {
                group.addTask { (worker.source, worker.start, await Self.waitForStream(worker.task, timeout: timeout)) }
            }
            var results: [(AudioSource, TimeInterval, Bool)] = []
            for await result in group { results.append(result) }
            return results
        }
        for (source, start, succeeded) in outcomes {
            if !succeeded, let progress = tracks[source] {
                let end = Double(progress.endFrame) / 16_000
                if end > start {
                    workspace.processingFailed(MeetingProcessingIssue(id: UUID(), kind: .transcription, source: source,
                        start: start, end: end, message: "在线说话人识别中断，原始录音已保存，可稍后补转录。"))
                }
            }
        }
        if workspace.record.phase == .finishing { try? workspace.complete() }
        await saveProgress()
        publish(finish: true)
    }

    private static func waitForStream(_ task: Task<Bool, Never>, timeout: TimeInterval) async -> Bool {
        let race = StreamCompletionRace()
        return await withCheckedContinuation { continuation in
            race.install(continuation)
            race.add(Task { race.finish(await task.value) })
            race.add(Task {
                do {
                    try await Task.sleep(for: .seconds(timeout))
                    task.cancel()
                    race.finish(false)
                } catch { /* The stream completed before the deadline. */ }
            })
        }
    }

    static func makeSegmenter(separating: Bool) -> SilenceEndpointSegmenter {
        guard separating else { return SilenceEndpointSegmenter() }
        var configuration = SilenceEndpointSegmenter.Configuration()
        configuration.minimumWindowFrames = 16_000
        configuration.maximumWindowFrames = SpeechSeparationModelStore.maximumSamples
        configuration.quietSearchFrames = 16_000
        return SilenceEndpointSegmenter(configuration: configuration)
    }

    /// Runs two-speaker separation on a window and transcribes each voice when
    /// both separated tracks contain speech. Returns nil to keep the existing
    /// mixture transcription path when separation is unavailable, fails, or
    /// finds only one active voice.
    private func separatedTranslations(samples: [Float], window: Window, separator: any SpeechSeparating) async -> [(RecognizedSpeech, SpeakerIdentity)]? {
        var padded = samples
        if padded.count < separator.maximumSamples {
            padded += [Float](repeating: 0, count: separator.maximumSamples - padded.count)
        }
        let tracks: [[Float]]
        do { tracks = try await separator.separate(padded) }
        catch { return nil }
        guard let overlap = SpeechSeparationAnalysis.overlap(in: tracks, mixture: padded) else { return nil }
        let lower = (try? await recognizer.recognize(overlap.lower)) ?? []
        let higher = (try? await recognizer.recognize(overlap.higher)) ?? []
        guard !lower.isEmpty || !higher.isEmpty else { return nil }
        let lowerIdentity = SpeakerIdentity(id: "separated-1", name: "说话人 1")
        let higherIdentity = SpeakerIdentity(id: "separated-2", name: "说话人 2")
        return lower.map { ($0, lowerIdentity) } + higher.map { ($0, higherIdentity) }
    }

    private func identifiedSpeech(_ results: [RecognizedSpeech], activities: [SpeakerActivity], identities: [Int: SpeakerIdentity]) -> [(RecognizedSpeech, SpeakerIdentity)] {
        func identity(start: TimeInterval, end: TimeInterval) -> SpeakerIdentity {
            let overlaps = activities.map { ($0, max(0, min(end, $0.end) - max(start, $0.start))) }.sorted { $0.1 > $1.1 }
            guard let best = overlaps.first, best.1 > 0, best.1 >= (end - start) * 0.5 else { return .unknown }
            if overlaps.count > 1, overlaps[1].0.localID != best.0.localID, abs(best.1 - overlaps[1].1) < 0.05 { return .unknown }
            return identities[best.0.localID] ?? .unknown
        }
        return results.flatMap { result -> [(RecognizedSpeech, SpeakerIdentity)] in
            guard !result.words.isEmpty else { return [(result, identity(start: result.start, end: result.end))] }
            var grouped: [(RecognizedSpeech, SpeakerIdentity)] = []
            for word in result.words where word.start.isFinite && word.end.isFinite && word.end > word.start {
                let speaker = identity(start: word.start, end: word.end)
                if let last = grouped.last, last.1 == speaker, word.start - last.0.end <= 1,
                   word.end - last.0.start <= 8,
                   last.0.text.trimmingCharacters(in: .whitespacesAndNewlines).last.map({
                       !"。！？.!?".contains($0) && !("，,；;".contains($0) && last.0.end - last.0.start >= 1.5)
                   }) == true {
                    grouped[grouped.count - 1] = (RecognizedSpeech(text: last.0.text + word.text, start: last.0.start, end: word.end, words: last.0.words + [word]), speaker)
                } else { grouped.append((RecognizedSpeech(text: word.text, start: word.start, end: word.end, words: [word]), speaker)) }
            }
            return grouped
        }
    }

    private func publish(finish: Bool = false) {
        let shouldFinish = finish && (saveState == .saved || workspace.record.startedAt == nil)
        for observer in observers.values {
            observer.yield(workspace.record)
            if shouldFinish { observer.finish() }
        }
        if shouldFinish { observers.removeAll() }
        if finish {
            for key in streamingTracks.keys { streamingTracks[key]?.drafts.removeAll() }
            draftObservers.values.forEach { $0.yield([]); $0.finish() }
            draftObservers.removeAll()
        }
    }

    private func persistCurrent() async throws {
        let snapshot = workspace.record
        let revision = snapshot.revision ?? 0
        savingOperations += 1
        publish()
        defer { savingOperations -= 1; publish() }
        do {
            try await archive.save(snapshot)
            savedRevision = max(savedRevision, revision)
            if let failure = saveFailure, failure.revision <= savedRevision { saveFailure = nil }
        } catch {
            if revision >= (saveFailure?.revision ?? -1) {
                saveFailure = (revision, "未能保存会议，请检查本机存储后重试：\(error.localizedDescription)")
            }
            throw error
        }
    }

    private func saveProgress() async {
        do { try await persistCurrent() }
        catch { /* saveState retains the storage failure and retry path. */ }
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func removeMeter(_ id: UUID) { meters[id] = nil }
    private func removeDraftObserver(_ id: UUID) { draftObservers[id] = nil }
    private func reportStreamingFailure(source: AudioSource) {
        guard workspace.record.phase == .recording else { return }
        let name = source == .microphone ? "麦克风" : "系统声音"
        errorMessage = "\(name)的在线转录已中断，录音仍在继续。结束会议后可对未完成的片段重新转录。"
        publish()
    }
    private func finishMeters() {
        inputLevels = [.microphone: 0, .system: 0]
        meters.values.forEach { $0.yield(inputLevels); $0.finish() }
        meters.removeAll()
    }
}
