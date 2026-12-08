import Foundation
import Testing
import MeetingScribeCore

@Test func onlineTranscriptionSendsA16kMonoWavAndReturnsTheRecognizedWindow() async throws {
    let response = try JSONSerialization.data(withJSONObject: ["text": "线上识别已返回"])
    let transport = FixtureTranscriptionHTTP(data: response)
    let recognizer = SiliconFlowSpeechRecognizer(
        apiKey: "test-only-key",
        transport: transport
    )

    try await recognizer.prepare()
    #expect(await recognizer.requiresNonOverlappingWindows)
    let result = try await recognizer.recognize([Float](repeating: 0.25, count: 16_000))

    #expect(result.map(\.text) == ["线上识别已返回"])
    #expect(result.first?.start == 0)
    #expect(result.first?.end == 1)
    let request = try #require(await transport.request)
    #expect(request.url?.absoluteString == "https://api.siliconflow.cn/v1/audio/transcriptions")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only-key")
    #expect(request.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data") == true)
    let body = try #require(request.httpBody)
    #expect(String(decoding: body, as: UTF8.self).contains("Qwen/Qwen3-ASR-1.7B"))
    #expect(body.range(of: Data("RIFF".utf8)) != nil)
}

@Test func onlineTranscriptionUsesTheSelectedSupportedModel() async throws {
    let transport = FixtureTranscriptionHTTP(data: Data("{\"text\":\"识别成功\"}".utf8))
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", modelID: "TeleAI/TeleSpeechASR", transport: transport)
    _ = try await recognizer.recognize([Float](repeating: 0.1, count: 16_000))
    let request = try #require(await transport.request)
    #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains("TeleAI/TeleSpeechASR"))
}

@Test func onlineTranscriptionRequiresAnApiKeyBeforeRecordingStarts() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: nil, transport: FixtureTranscriptionHTTP(data: Data()))

    await #expect(throws: CloudTranscriptionError.missingAPIKey) {
        try await recognizer.prepare()
    }
}

@Test func transcriptionConnectionCheckUsesGeneratedAudioOnly() async throws {
    let recognizer = ConnectionProbeRecognizer()
    try await TranscriptionConnectionCheck.run(using: recognizer)
    let samples = await recognizer.samples
    #expect(samples.count == 16_000)
    #expect(samples.allSatisfy { abs($0) <= 0.05 })
    #expect(samples.contains { abs($0) > 0.01 })
}

@Test func transcriptionConnectionCheckExercisesTheOnlineRequest() async throws {
    let transport = FixtureTranscriptionHTTP(data: Data("{\"text\":\"\"}".utf8))
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "synthetic-key", transport: transport)
    try await TranscriptionConnectionCheck.run(using: recognizer)
    let request = try #require(await transport.request)
    #expect(request.url == SiliconFlowSpeechRecognizer.endpoint)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-key")
    #expect(try #require(request.httpBody).range(of: Data("RIFF".utf8)) != nil)
}

private actor ConnectionProbeRecognizer: SpeechRecognizing {
    private(set) var samples: [Float] = []
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        self.samples = samples
        return []
    }
}

@Test func onlineTranscriptionCanLoadItsKeyAsynchronouslyDuringPreparation() async throws {
    let keySource = DelayedTranscriptionKey()
    let transport = FixtureTranscriptionHTTP(data: Data("{\"text\":\"已识别\"}".utf8))
    let recognizer = SiliconFlowSpeechRecognizer(apiKeyProvider: { await keySource.read() }, transport: transport)
    let preparation = Task { try await recognizer.prepare() }
    await keySource.waitUntilRequested()
    await keySource.release()
    try await preparation.value
    _ = try await recognizer.recognize([Float](repeating: 0.1, count: 16_000))
    #expect(await keySource.readCount == 1)
    #expect(await transport.request?.value(forHTTPHeaderField: "Authorization") == "Bearer async-key")
}

@Test func cancellingDuringKeyLookupDoesNotStartAnOnlineRequest() async throws {
    let keySource = DelayedTranscriptionKey()
    let transport = FixtureTranscriptionHTTP(data: Data("{\"text\":\"不应请求\"}".utf8))
    let recognizer = SiliconFlowSpeechRecognizer(apiKeyProvider: { await keySource.read() }, transport: transport)
    let task = Task { try await recognizer.recognize([Float](repeating: 0.1, count: 16_000)) }
    await keySource.waitUntilRequested()
    task.cancel()
    await keySource.release()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await transport.request == nil)
}

private actor DelayedTranscriptionKey {
    private var pending: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var readCount = 0
    func read() async -> String? {
        readCount += 1
        await withCheckedContinuation { continuation in
            pending = continuation
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
        return "async-key"
    }
    func waitUntilRequested() async {
        if pending == nil { await withCheckedContinuation { waiters.append($0) } }
    }
    func release() { pending?.resume(); pending = nil }
}

@Test func malformedOnlineTranscriptionIsReportedInsteadOfSilentlyLosingAudio() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test-only-key", transport: FixtureTranscriptionHTTP(data: Data("{}".utf8)))
    await #expect(throws: CloudTranscriptionError.invalidResponse) {
        try await recognizer.recognize([Float](repeating: 0.25, count: 16_000))
    }
}

@Test func anEmptyValidOnlineTranscriptionRepresentsSilence() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test-only-key", transport: FixtureTranscriptionHTTP(data: Data("{\"text\":\"  \"}".utf8)))
    #expect(try await recognizer.recognize([Float](repeating: 0, count: 16_000)).isEmpty)
}

@Test func onlineTranscriptionRemovesModelControlTokensWithoutDiscardingSpeech() async throws {
    let data = try JSONSerialization.data(withJSONObject: ["text": "<|zh|>会议明天开始。<|endoftext|>"])
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: FixtureTranscriptionHTTP(data: data))
    #expect(try await recognizer.recognize([Float](repeating: 0.1, count: 16_000)).map(\.text) == ["会议明天开始。"])
}

@Test func onlineTranscriptionCancellationIsNotReportedAsANetworkFailure() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: CancelledTranscriptionHTTP())
    await #expect(throws: CancellationError.self) {
        try await recognizer.recognize([Float](repeating: 0.1, count: 16_000))
    }
}

private struct CancelledTranscriptionHTTP: TranscriptionHTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.cancelled) }
}

@Test func anUnresponsiveSpeechTransportCannotBlockTranscriptionPastItsDeadline() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: UnresponsiveSpeechTransport(), requestTimeout: 0.05)
    let start = ContinuousClock.now
    await #expect(throws: CloudTranscriptionError.timedOut) {
        _ = try await recognizer.recognize([Float](repeating: 0.1, count: 16_000))
    }
    #expect(start.duration(to: .now) < .seconds(1))
}

@Test func cancellingAnUnresponsiveSpeechRequestReturnsWithoutWaitingForTheTransport() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: UnresponsiveSpeechTransport(), requestTimeout: 5)
    let task = Task { try await recognizer.recognize([Float](repeating: 0.1, count: 16_000)) }
    try await Task.sleep(for: .milliseconds(50))
    let start = ContinuousClock.now
    task.cancel()
    await #expect(throws: CancellationError.self) { _ = try await task.value }
    #expect(start.duration(to: .now) < .seconds(1))
}

private struct UnresponsiveSpeechTransport: TranscriptionHTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { continuation.resume() }
        }
        throw URLError(.cannotConnectToHost)
    }
}

@Test func speechTimeoutLeavesTheRecordedAudioAsARetryableGap() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: UnresponsiveSpeechTransport(), requestTimeout: 0.05)
    let session = RecordingSession(title: "转录超时保留录音", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 16_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive)
    try await session.start()
    let stopped = await session.stop()
    let issue = try #require(stopped.processingIssues?.first { $0.kind == .transcription })
    #expect(issue.start == 0 && issue.end == 1)
    #expect(issue.message.contains("超时"))
    let audio = Utterance(text: "原音", start: 0, end: 1, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: audio, in: stopped.id).count == 16_000)
}

@Test func malformedOnlineResponseKeepsTheAudioAsAReviewableGap() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test-only-key", transport: FixtureTranscriptionHTTP(data: Data("{}".utf8)))
    let session = RecordingSession(title: "在线转录异常", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive)
    try await session.start()
    let stopped = await session.stop()
    let reopened = try await MeetingArchive(directory: root).load(stopped.id)
    let issue = try #require(reopened.processingIssues?.first)
    #expect(issue.kind == .transcription)
    #expect(issue.start == 0 && issue.end == 6)
    let clip = Utterance(text: "", start: 0, end: 6, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: clip, in: stopped.id).count == 96_000)
}

@Test func aSavedTranscriptionGapCanBeRetriedWithoutLosingOtherSpeech() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone, start: 0, end: 6, message: "转录失败")
    var meeting = MeetingRecord(title: "补转录", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    meeting.utterances = [Utterance(text: "已有发言", start: 6, end: 7, source: .microphone, speaker: .you)]
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 112_000), source: .microphone, at: 0, to: meeting.id)
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: FixtureTranscriptionHTTP(data: Data("{\"text\":\"补回的发言\"}".utf8)))
    let result = try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: recognizer)
    #expect(result.utterances.map(\.text) == ["补回的发言", "已有发言"])
    #expect(result.processingIssues?.isEmpty == true)
    #expect(try await archive.load(meeting.id).utterances.map(\.text) == ["补回的发言", "已有发言"])
}

@Test func retryingAnInterruptedStreamDoesNotDuplicateAlreadyRecognizedSpeech() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .system, start: 0, end: 6, message: "在线流中断")
    let known = Utterance(text: "已经确认的发言", start: 0, end: 2, source: .system, speaker: SpeakerIdentity(id: "contact:test", name: "陈宇"))
    var meeting = MeetingRecord(title: "流式补转录", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    meeting.utterances = [known]
    try await archive.save(meeting)
    let audio = [Float](repeating: 0.1, count: 32_000) + [Float](repeating: 0.2, count: 64_000)
    try await archive.appendAudio(audio, source: .system, at: 0, to: meeting.id)
    let recognizer = RetryWindowProbe()
    let result = try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: recognizer)
    #expect(await recognizer.windows.flatMap { $0 } == Array(audio.dropFirst(32_000)))
    #expect(result.utterances == [known])
    #expect(result.processingIssues?.isEmpty == true)
}

@Test func gapRetrySkipsOverlappingSpeechOnlyOnTheSameAudioSource() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .system, start: 0, end: 8, message: "在线流中断")
    var meeting = MeetingRecord(title: "双音源补转录", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    meeting.utterances = [
        Utterance(text: "远端一", start: 1, end: 3, source: .system, speaker: .remote),
        Utterance(text: "远端二", start: 2, end: 4, source: .system, speaker: .remote),
        Utterance(text: "远端三", start: 6, end: 7, source: .system, speaker: .remote),
        Utterance(text: "本地发言", start: 4, end: 6, source: .microphone, speaker: .you)
    ]
    try await archive.save(meeting)
    let audio = (0..<8).flatMap { second in [Float](repeating: Float(second + 1) / 10, count: 16_000) }
    try await archive.appendAudio(audio, source: .system, at: 0, to: meeting.id)
    let recognizer = RetryWindowProbe()
    let result = try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: recognizer)
    let retried = await recognizer.windows.flatMap { $0 }
    #expect(retried == Array(audio[0..<16_000]) + Array(audio[64_000..<96_000]) + Array(audio[112_000..<128_000]))
    #expect(result.utterances.count == 4)
}

@Test func aFailedGapRetryPreservesTheIssueAndAudio() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone, start: 0, end: 6, message: "转录失败")
    var meeting = MeetingRecord(title: "补转录失败", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 96_000), source: .microphone, at: 0, to: meeting.id)
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: "test", transport: FixtureTranscriptionHTTP(data: Data("{}".utf8)))
    await #expect(throws: CloudTranscriptionError.invalidResponse) {
        try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: recognizer)
    }
    let saved = try await archive.load(meeting.id)
    #expect(saved.processingIssues?.first?.id == gap.id)
    #expect(saved.utterances.isEmpty)
    let clip = Utterance(text: "", start: 0, end: 6, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: clip, in: meeting.id).count == 96_000)
}

@Test func gapRetryDoesNotOverwriteAConcurrentArchiveChange() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone, start: 0, end: 6, message: "转录失败")
    var meeting = MeetingRecord(title: "并发补转录", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 96_000), source: .microphone, at: 0, to: meeting.id)
    let recognizer = GatedRetryRecognizer()
    let meetingID = meeting.id
    let retry = Task { try await archive.retryTranscription(issueID: gap.id, in: meetingID, recognizer: recognizer) }
    await recognizer.waitUntilStarted()
    _ = try await archive.finalize(meetingID)
    await recognizer.release()
    await #expect(throws: WorkspaceError.self) { try await retry.value }
    let saved = try await archive.load(meeting.id)
    #expect(saved.phase == .archived)
    #expect(saved.processingIssues?.first?.id == gap.id)
    #expect(saved.utterances.isEmpty)
}

@Test func aLongGapRetryThatFailsPartwayKeepsTheEntireGapForRetry() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone, start: 0, end: 12, message: "未转录")
    var meeting = MeetingRecord(title: "长片段重试", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 192_000), source: .microphone, at: 0, to: meeting.id)
    await #expect(throws: CloudTranscriptionError.timedOut) {
        try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: SecondWindowFails())
    }
    let saved = try await archive.load(meeting.id)
    #expect(saved.utterances.isEmpty)
    #expect(saved.processingIssues?.first?.id == gap.id)
    #expect(saved.processingIssues?.first?.end == 12)
}

@Test func retryingALongGapUsesQuietBoundariesWithoutRepeatingAudio() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone, start: 0, end: 12, message: "未转录")
    var meeting = MeetingRecord(title: "补录分段", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    try await archive.save(meeting)
    var samples = [Float](repeating: 0.2, count: 192_000)
    for index in 67_200..<70_400 { samples[index] = 0.0001 }
    try await archive.appendAudio(samples, source: .microphone, at: 0, to: meeting.id)
    let recognizer = RetryWindowProbe()
    _ = try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: recognizer)
    let windows = await recognizer.windows
    #expect(windows.count == 3)
    #expect(windows[0].count < 96_000)
    #expect(windows.flatMap { $0 } == samples)
}

private actor RetryWindowProbe: SpeechRecognizing {
    private(set) var windows: [[Float]] = []
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] { windows.append(samples); return [] }
}

@Test func aRetryWithInvalidSpeechTimingKeepsTheOriginalGap() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone, start: 0, end: 6, message: "未转录")
    var meeting = MeetingRecord(title: "错误时间", mode: .online)
    meeting.phase = .review
    meeting.processingIssues = [gap]
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 96_000), source: .microphone, at: 0, to: meeting.id)
    await #expect(throws: ArchiveError.invalidRecognition) {
        try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: InvalidTimingRecognizer())
    }
    let saved = try await archive.load(meeting.id)
    #expect(saved.processingIssues?.first?.id == gap.id)
    #expect(saved.utterances.isEmpty)
}

private struct InvalidTimingRecognizer: SpeechRecognizing {
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        [RecognizedSpeech(text: "不能丢弃的文字", start: 8, end: 9)]
    }
}

private actor SecondWindowFails: SpeechRecognizing {
    private var count = 0
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        count += 1
        if count == 2 { throw CloudTranscriptionError.timedOut }
        return [RecognizedSpeech(text: "第一段", start: 0, end: 5)]
    }
}

private actor GatedRetryRecognizer: SpeechRecognizing {
    private var pending: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        await withCheckedContinuation { continuation in
            pending = continuation
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
        return [RecognizedSpeech(text: "补回内容", start: 0, end: 2)]
    }
    func waitUntilStarted() async {
        if pending == nil { await withCheckedContinuation { waiters.append($0) } }
    }
    func release() { pending?.resume(); pending = nil }
}

private actor FixtureTranscriptionHTTP: TranscriptionHTTPTransport {
    let data: Data
    var request: URLRequest?

    init(data: Data) { self.data = data }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        self.request = request
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
