import Foundation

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
}

/// External model boundary; production and test engines return the same domain results.
public protocol SpeechRecognizing: Sendable {
    var contextLookback: TimeInterval { get async }
    func prepare() async throws
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech]
}

public extension SpeechRecognizing {
    var contextLookback: TimeInterval { get async { 0 } }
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
    private let archive: MeetingArchive
    private let speakerAnalyzer: (any SpeakerAnalyzing)?
    private var speakerTracker = MeetingSpeakerTracker()
    private var voiceObservations: [UUID: VoiceObservation] = [:]
    private var captureTask: Task<Void, Never>?
    private var sourceEventTask: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var tracks: [AudioSource: TrackProgress] = [:]
    private var lookbackFrames = 0
    private var isStarting = false
    private var cancelled = false
    private var observers: [UUID: AsyncStream<MeetingRecord>.Continuation] = [:]
    private var meters: [UUID: AsyncStream<[AudioSource: Float]>.Continuation] = [:]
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
    public func voiceObservation(for utteranceID: UUID) -> VoiceObservation? { voiceObservations[utteranceID] }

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

    public init(title: String, mode: MeetingMode, capture: any AudioCapturing, recognizer: any SpeechRecognizing, archive: MeetingArchive, speakerAnalyzer: (any SpeakerAnalyzing)? = nil, recordingSettings: MeetingRecordingSettings? = nil) {
        workspace = MeetingWorkspace(title: title, mode: mode, recordingSettings: recordingSettings)
        self.capture = capture
        self.recognizer = recognizer
        self.archive = archive
        self.speakerAnalyzer = speakerAnalyzer
    }

    public func start() async throws {
        guard !isStarting, workspace.record.phase == .preparing else { throw WorkspaceError.invalidTransition }
        isStarting = true
        defer { isStarting = false }
        do {
            try workspace.beginPreparation()
            preparationStage = .transcriptionModel
            publish()
            try await recognizer.prepare()
            let lookback = await recognizer.contextLookback
            lookbackFrames = lookback.isFinite ? Int(min(24, max(0, lookback)) * 16_000) : 0
            if workspace.record.mode == .inPerson {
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
                if !packet.samples.isEmpty {
                    inputLevels[packet.source] = Float(sqrt(packet.samples.reduce(Double(0)) { $0 + Double($1) * Double($1) } / Double(packet.samples.count)))
                    meters.values.forEach { $0.yield(inputLevels) }
                }
                var progress = tracks[packet.source] ?? TrackProgress()
                progress.endFrame = max(progress.endFrame, Int((packet.start * 16_000).rounded()) + packet.samples.count)
                while progress.nextFrame + 96_000 <= progress.endFrame {
                    jobs.yield(Window(source: packet.source, startFrame: max(0, progress.nextFrame - lookbackFrames), endFrame: progress.nextFrame + 96_000))
                    progress.scheduledEnd = progress.nextFrame + 96_000
                    progress.nextFrame += 80_000
                }
                tracks[packet.source] = progress
            }
        } catch {
            errorMessage = error.localizedDescription
            workspace.recordingInterrupted(error.localizedDescription)
            await capture.stop()
        }
        if workspace.record.phase == .recording { try? workspace.requestStop(at: Date()) }
        finishMeters()
        publish()
        await saveProgress()
        for source in [AudioSource.microphone, .system] {
            if let progress = tracks[source], progress.endFrame > progress.scheduledEnd {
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
                if let available = tracks[scheduled.source]?.endFrame, available > scheduled.endFrame + 80_000 {
                    let end = min(available, max(scheduled.endFrame, processed + max(80_000, lookbackFrames)))
                    window = Window(source: scheduled.source, startFrame: max(0, end - 96_000 - lookbackFrames), endFrame: end)
                }
                processedEnds[scheduled.source] = window.endFrame
            }
            do {
                let clip = Utterance(text: "", start: window.start, end: window.end, source: window.source, speaker: .unknown)
                var samples = try await archive.audioSamples(for: clip, in: workspace.record.id)
                guard samples.contains(where: { abs($0) > 0.000_01 }) else { continue }
                if samples.count < 96_000 { samples += [Float](repeating: 0, count: 96_000 - samples.count) }
                let results = try await recognizer.recognize(samples)
                var activities: [SpeakerActivity] = []
                if workspace.record.mode == .inPerson, let speakerAnalyzer {
                    do { activities = try await speakerAnalyzer.analyze(samples) }
                    catch {
                        let message = "说话人识别暂不可用，文字和原音继续保存：\(error.localizedDescription)"
                        errorMessage = message
                        workspace.processingFailed(MeetingProcessingIssue(id: UUID(), kind: .speakerIdentification, source: window.source, start: window.start, end: window.end, message: message))
                    }
                }
                let identities = speakerTracker.identify(activities)
                let voiceModelID = await speakerAnalyzer?.modelID ?? ""
                let earlierSpeech = workspace.record.utterances
                let retainedBoundary = earlierSpeech.filter {
                    $0.source == window.source && $0.start < window.start && $0.end > window.start
                }.map(\.end).max() ?? window.start
                var revisedIDs = Set<UUID>()
                for (recognized, speaker) in identifiedSpeech(results, activities: activities, identities: identities) {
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
                    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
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
        if workspace.record.phase == .finishing { try? workspace.complete() }
        await saveProgress()
        publish(finish: true)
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
    private func finishMeters() {
        inputLevels = [.microphone: 0, .system: 0]
        meters.values.forEach { $0.yield(inputLevels); $0.finish() }
        meters.removeAll()
    }
}
