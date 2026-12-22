import Foundation
import Testing
import MeetingScribeCore

@Test(.timeLimit(.minutes(1))) func preparationReportsTheModelCheckpointBeforeAudioSourcesAreStarted() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let recognizer = PreparationGateRecognizer()
    let session = RecordingSession(title: "准备状态", mode: .online,
        capture: FixtureCapture(packets: []), recognizer: recognizer,
        archive: try MeetingArchive(directory: root))
    let starting = Task { try await session.start() }
    await recognizer.waitUntilPreparationBegins()
    #expect(await session.preparationStage == .transcriptionModel)
    #expect((await session.record).phase == .loading)
    await recognizer.releasePreparation()
    try await starting.value
    #expect(await session.preparationStage == .ready)
}

@Test func aMissingTranscriptionModelProducesAnActionableSavedFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = RecordingSession(title: "模型缺失", mode: .online,
        capture: FixtureCapture(packets: []), recognizer: MissingModelRecognizer(),
        archive: try MeetingArchive(directory: root))

    do {
        try await session.start()
        Issue.record("模型缺失时不应开始会议")
    } catch {
        #expect(error.localizedDescription.contains("Model not found"))
    }

    let record = await session.record
    let expected = "在线转录服务未返回可用结果。请检查在线服务配置和网络后重试；已保存的录音仍可补转录。"
    #expect(record.phase == .failed)
    #expect(record.failureMessage == expected)
    #expect(await session.errorMessage == expected)
    #expect(await session.preparationStage == .failed)
    #expect(!expected.contains("本地模型"))
}

private actor MissingModelRecognizer: SpeechRecognizing {
    func prepare() async throws { throw NSError(domain: "WhisperKit", code: 404, userInfo: [NSLocalizedDescriptionKey: "Model not found. Please check the model or repo name."]) }
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] { [] }
}

private actor PreparationGateRecognizer: SpeechRecognizing {
    private var started = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var release = false

    func prepare() async throws {
        started = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
        while !release { await Task.yield() }
    }

    func waitUntilPreparationBegins() async {
        if started { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func releasePreparation() { release = true }

    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] { [] }
}

@Test func reopeningAMeetingKeepsTheRecordingSettingsUsedForThatSession() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let settings = MeetingRecordingSettings(transcriptionModel: "fixture-whisper-large", systemAudioEnabled: false,
        speakerModelID: "fixture-speaker-v3", expectedSpeakers: 3,
        assistantProvider: "ollama", assistantModel: "qwen2.5:7b", transcriptionProvider: "siliconFlow")
    let session = RecordingSession(title: "所用设置留档", mode: .inPerson, capture: FixtureCapture(packets: []),
        recognizer: FixtureRecognizer(), archive: archive, recordingSettings: settings)
    try await session.start()
    let record = await session.stop()
    let restored = try await MeetingArchive(directory: root).load(record.id)
    #expect(restored.recordingSettings == settings)
    #expect(restored.recordingSettings?.transcriptionModel == "fixture-whisper-large")
    #expect(restored.recordingSettings?.systemAudioEnabled == false)
    #expect(restored.recordingSettings?.expectedSpeakers == 3)
    #expect(restored.recordingSettings?.assistantProvider == "ollama")
    #expect(restored.recordingSettings?.assistantModel == "qwen2.5:7b")
    #expect(restored.recordingSettings?.transcriptionProvider == "siliconFlow")
}

actor FixtureCapture: AudioCapturing {
    let packets: [AudioPacket]
    init(packets: [AudioPacket]) { self.packets = packets }
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        AsyncThrowingStream { continuation in
            for packet in packets { continuation.yield(packet) }
            continuation.finish()
        }
    }
    func stop() async {}
}

@Test func inPersonSpeakerLabelsStayStableWhenLocalModelClusterNumbersChange() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let recognizer = ScriptedRecognizer([
        [RecognizedSpeech(text: "甲发言", start: 0, end: 1), RecognizedSpeech(text: "乙发言", start: 2, end: 3)],
        [RecognizedSpeech(text: "乙继续", start: 0, end: 1), RecognizedSpeech(text: "甲继续", start: 2, end: 3)]
    ])
    let speakers = ScriptedSpeakerAnalyzer([
        [SpeakerActivity(localID: 0, start: 0, end: 1, embedding: [1, 0]), SpeakerActivity(localID: 1, start: 2, end: 3, embedding: [0, 1])],
        [SpeakerActivity(localID: 0, start: 0, end: 1, embedding: [0, 1]), SpeakerActivity(localID: 1, start: 2, end: 3, embedding: [1, 0])]
    ])
    let session = RecordingSession(title: "线下识别", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 176_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive, speakerAnalyzer: speakers)
    try await session.start()
    let record = await session.stop()
    #expect(record.utterances.map(\.speaker.name) == ["说话人 1", "说话人 2", "说话人 2", "说话人 1"])
}

private actor ScriptedSpeakerAnalyzer: SpeakerAnalyzing {
    let modelID = "fixture-speaker-v1"
    var outputs: [[SpeakerActivity]]
    init(_ outputs: [[SpeakerActivity]]) { self.outputs = outputs }
    func prepare() async throws {}
    func analyze(_ samples: [Float]) async throws -> [SpeakerActivity] { outputs.isEmpty ? [] : outputs.removeFirst() }
}

@Test func recognizedNameHomophonesAreCorrectedBeforeSpeechIsSaved() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "术语纠错", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0)]),
        recognizer: ScriptedRecognizer([[RecognizedSpeech(text: "他他只要下总同意就行", start: 0, end: 5)]]),
        archive: archive, glossary: TranscriptionGlossary(entries: ["夏总=下属"]))
    try await session.start()
    let record = await session.stop()
    #expect(record.utterances.map(\.text) == ["他他只要夏总同意就行"])
}

@Test func aSystemAudioInterruptionIsSavedWhileMicrophoneRecordingContinues() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "源中断", mode: .online, capture: InterruptedSourceCapture(), recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let record = await session.stop()
    #expect(record.phase == .review)
    #expect(record.utterances.map(\.text) == ["麦克风内容"])
    let issue = try #require(try await archive.load(record.id).sourceIssues?.first)
    #expect(issue.source == .system)
    #expect(issue.start == 1)
    #expect(issue.end == nil)
    #expect(issue.message == "系统声音断开，麦克风继续")
}

private actor InterruptedSourceCapture: AudioCapturing {
    var events: AsyncStream<CaptureSourceEvent>.Continuation?
    func sourceEvents() async -> AsyncStream<CaptureSourceEvent> {
        let (stream, continuation) = AsyncStream<CaptureSourceEvent>.makeStream()
        events = continuation
        return stream
    }
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        events?.yield(.interrupted(source: .system, at: 1, message: "系统声音断开，麦克风继续"))
        events?.finish()
        return AsyncThrowingStream { continuation in
            continuation.yield(AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0))
            continuation.finish()
        }
    }
    func stop() async {}
}

@Test func retryingAnInterruptedSourceClosesItsSavedGapWithoutStartingANewMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "源恢复", mode: .online, capture: RetryingSourceCapture(), recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let originalID = await session.record.id
    try await session.retrySource(.system)
    let record = await session.stop()
    #expect(record.id == originalID)
    #expect(record.sourceIssues?.first?.start == 1)
    #expect(record.sourceIssues?.first?.end == 4)
    #expect(record.utterances.map(\.text) == ["麦克风内容"])
}

private actor RetryingSourceCapture: AudioCapturing {
    var events: AsyncStream<CaptureSourceEvent>.Continuation?
    var audio: AsyncThrowingStream<AudioPacket, Error>.Continuation?
    func sourceEvents() async -> AsyncStream<CaptureSourceEvent> {
        let (stream, continuation) = AsyncStream<CaptureSourceEvent>.makeStream()
        events = continuation; return stream
    }
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        let (stream, continuation) = AsyncThrowingStream<AudioPacket, Error>.makeStream()
        audio = continuation
        events?.yield(.interrupted(source: .system, at: 1, message: "系统声音中断"))
        return stream
    }
    func retrySource(_ source: AudioSource) async throws {
        events?.yield(.resumed(source: source, at: 4))
        audio?.yield(AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0))
    }
    func stop() async { audio?.finish(); events?.finish() }
}

@Test func inputMetersShowBothRealSourceLevelsAndReturnToZeroAfterCaptureStops() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = RecordingSession(title: "输入电平", mode: .online, capture: FixtureCapture(packets: [
        AudioPacket(samples: [Float](repeating: 0.1, count: 16_000), source: .microphone, start: 0),
        AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: 0)
    ]), recognizer: FixtureRecognizer(), archive: try MeetingArchive(directory: root))
    let stream = await session.meterUpdates()
    let observed = Task { var values: [[AudioSource: Float]] = []; for await value in stream { values.append(value) }; return values }
    try await session.start()
    _ = await session.stop()
    let values = await observed.value
    #expect(values.contains { abs(($0[.microphone] ?? 0) - 0.1) < 0.001 && abs(($0[.system] ?? 0) - 0.2) < 0.001 })
    #expect(values.last?[.microphone] == 0)
    #expect(values.last?[.system] == 0)
}

@Test func aSpeakerReferenceRetainsItsModelAndAudioQuality() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let speakers = ScriptedSpeakerAnalyzer([[SpeakerActivity(localID: 0, start: 0, end: 4, embedding: [1, 0])]])
    let session = RecordingSession(title: "声纹参考", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 64_000), source: .microphone, start: 0)]),
        recognizer: ScriptedRecognizer([[RecognizedSpeech(text: "我来说明完整发布安排", start: 0, end: 4)]]), archive: archive, speakerAnalyzer: speakers)
    try await session.start()
    let record = await session.stop()
    let speech = try #require(record.utterances.first)
    let reference = try #require(await session.voiceObservation(for: speech.id))
    #expect(reference.modelID == "fixture-speaker-v1")
    #expect(reference.duration == 4)
    #expect(abs(reference.rms - 0.1) < 0.001)
    #expect(!reference.hasOverlap)
}

@Test func wordTimingSplitsATranscriptWhenTwoPeopleTakeTurnsInsideOneModelSegment() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let recognizer = ScriptedRecognizer([[RecognizedSpeech(text: "先验收再上线", start: 0, end: 4, words: [
        RecognizedWord(text: "先验收", start: 0, end: 2), RecognizedWord(text: "再上线", start: 2, end: 4)
    ])]])
    let speakers = ScriptedSpeakerAnalyzer([[
        SpeakerActivity(localID: 0, start: 0, end: 2, embedding: [1, 0]),
        SpeakerActivity(localID: 1, start: 2, end: 4, embedding: [0, 1])
    ]])
    let session = RecordingSession(title: "发言边界", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 64_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive, speakerAnalyzer: speakers)
    try await session.start()
    let record = await session.stop()
    #expect(record.utterances.map(\.text) == ["先验收", "再上线"])
    #expect(record.utterances.map(\.speaker.name) == ["说话人 1", "说话人 2"])
    #expect(record.utterances.map(\.start) == [0, 2])
    #expect(record.utterances.map(\.end) == [2, 4])
}

actor FixtureRecognizer: SpeechRecognizing {
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        [RecognizedSpeech(text: samples.first == 0.2 ? "远端内容" : "麦克风内容", start: 0, end: 2)]
    }
}

@Test func aStreamedSpeakerResultIsSavedWithItsOriginalAudio() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let session = RecordingSession(title: "流式录音", mode: .online, capture: capture, recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive)
    try await session.start()
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 32_000), source: .system, start: 0))
    let recordID = await session.record.id
    let clip = Utterance(text: "音频", start: 0, end: 1, source: .system, speaker: .unknown)
    for _ in 0..<100 {
        if (try? await archive.audioSamples(for: clip, in: recordID).count) == 16_000 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let streamID = try await session.beginStreamingTranscript(source: .system, at: 0)
    var stream = OnlineSpeakerStream()
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"远端确认预算。","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":1000}}"#.utf8))
    try await session.applyStreamingTranscript(stream.sentences, for: streamID)
    let stopped = await session.stop()
    let restored = try await archive.load(stopped.id)
    let utterance = try #require(restored.utterances.first { $0.text == "远端确认预算。" })
    #expect(utterance.start == 0 && utterance.end == 1)
    #expect(utterance.speaker.name == "说话人 2")
    #expect(try await archive.audioSamples(for: utterance, in: stopped.id).first == 0.2)
}

@Test func streamingDraftUpdatesBeforeTheFinalSentenceWithoutSavingUnconfirmedText() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let session = RecordingSession(title: "实时草稿", mode: .online, capture: capture, recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive)
    try await session.start()
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 32_000), source: .system, start: 0))
    let recordID = await session.record.id
    let clip = Utterance(text: "音频", start: 0, end: 1, source: .system, speaker: .unknown)
    for _ in 0..<100 {
        if (try? await archive.audioSamples(for: clip, in: recordID).count) == 16_000 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let track = try await session.beginStreamingTranscript(source: .system, at: 0)
    var stream = OnlineSpeakerStream()
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"讨论预","sentence_type":0,"sentence_id":0,"speaker_id":-1,"start_time":0,"end_time":500}}"#.utf8))
    try await session.applyStreamingTranscript(stream.changedSentences, for: track)
    #expect(await session.streamingDrafts.map(\.text) == ["讨论预"])
    #expect((try await archive.load(recordID)).utterances.isEmpty)
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"讨论预算。","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":1000}}"#.utf8))
    try await session.applyStreamingTranscript(stream.changedSentences, for: track)
    #expect(await session.streamingDrafts.isEmpty)
    #expect(await session.record.utterances.map(\.text) == ["讨论预算。"])
    _ = await session.stop()
}

private struct PreparationGateRecognizerForEmptySpeech: SpeechRecognizing {
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] { [] }
}

@Test(.timeLimit(.minutes(1))) func aSpeakerStreamSendsAudioAndSavesItsResultInTheMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let session = RecordingSession(title: "流式端到端", mode: .online, capture: capture, recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive)
    try await session.start()
    let samples = [Float](repeating: 0.2, count: 16_000)
    await capture.emit(AudioPacket(samples: samples, source: .system, start: 0))
    let meetingID = await session.record.id
    let clip = Utterance(text: "片段", start: 0, end: 1, source: .system, speaker: .unknown)
    for _ in 0..<100 {
        if (try? await archive.audioSamples(for: clip, in: meetingID).count) == 16_000 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let socket = EndToEndSpeakerSocket()
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "remote")
    let pacer = FixtureSpeakerPacer()
    let (packets, continuation) = AsyncStream<AudioPacket>.makeStream()
    continuation.yield(AudioPacket(samples: samples, source: .system, start: 0))
    continuation.finish()
    try await OnlineSpeakerRecordingBridge.run(connection: connection, session: session, source: .system, start: 0, packets: packets, pacer: pacer)
    #expect(await socket.audioPacketSizes == [6400, 6400, 6400, 6400, 6400])
    #expect(await pacer.sampleCounts == [3200, 3200, 3200, 3200, 3200])
    let stopped = await session.stop()
    let stored = try await archive.load(stopped.id)
    let utterance = try #require(stored.utterances.first { $0.text == "在线会议发言。" })
    #expect(utterance.speaker.name == "说话人 1")
    #expect(try await archive.audioSamples(for: utterance, in: stopped.id).count == 16_000)
}

private actor EndToEndSpeakerSocket: OnlineSpeakerSocket {
    private var pending = [#"{"code":0,"voice_id":"remote"}"#]
    private var waiter: CheckedContinuation<String, Error>?
    private(set) var audioPacketSizes: [Int] = []
    func connect() async throws {}
    func send(_ message: OnlineSpeakerSocketMessage) async throws {
        switch message {
        case .binary(let bytes):
            audioPacketSizes.append(bytes.count)
            push(#"{"code":0,"voice_id":"remote","sentences":{"sentence_list":[{"sentence":"在线会议发言。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":0,"end_time":1000}]}}"#)
        case .text:
            push(#"{"code":0,"voice_id":"remote","final":1}"#)
        }
    }
    private func push(_ value: String) {
        if let waiter { self.waiter = nil; waiter.resume(returning: value) }
        else { pending.append(value) }
    }
    func receive() async throws -> String {
        if !pending.isEmpty { return pending.removeFirst() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func close() async { waiter?.resume(throwing: CancellationError()); waiter = nil }
}

private actor FixtureSpeakerPacer: OnlineSpeakerPacing {
    private(set) var sampleCounts: [Int] = []
    func waitBeforeSending(sampleCount: Int) async throws { sampleCounts.append(sampleCount) }
}

@Test(.timeLimit(.minutes(1))) func theOnlineBridgePublishesDraftsBeforeItsFinalResult() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let session = RecordingSession(title: "实时在线识别", mode: .online, capture: capture, recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive)
    try await session.start()
    let samples = [Float](repeating: 0.2, count: 16_000)
    await capture.emit(AudioPacket(samples: samples, source: .system, start: 0))
    let meetingID = await session.record.id
    let clip = Utterance(text: "片段", start: 0, end: 1, source: .system, speaker: .unknown)
    for _ in 0..<100 {
        if (try? await archive.audioSamples(for: clip, in: meetingID).count) == 16_000 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let socket = DraftSpeakerSocket()
    let (packets, continuation) = AsyncStream<AudioPacket>.makeStream()
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "remote")
    let bridge = Task { try await OnlineSpeakerRecordingBridge.run(connection: connection, session: session, source: .system, start: 0, packets: packets, pacer: FixtureSpeakerPacer()) }
    continuation.yield(AudioPacket(samples: samples, source: .system, start: 0))
    for _ in 0..<100 {
        if await !session.streamingDrafts.isEmpty { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await session.streamingDrafts.map(\.text) == ["在线发言"])
    #expect(await session.record.utterances.isEmpty)
    await socket.sendFinal()
    continuation.finish()
    try await bridge.value
    #expect(await session.record.utterances.map(\.text) == ["在线发言完成。"])
    #expect(await session.streamingDrafts.isEmpty)
    _ = await session.stop()
}

private actor DraftSpeakerSocket: OnlineSpeakerSocket {
    private var pending = [#"{"code":0,"voice_id":"remote"}"#]
    private var waiter: CheckedContinuation<String, Error>?
    private var sentDraft = false
    func connect() async throws {}
    func send(_ message: OnlineSpeakerSocketMessage) async throws {
        switch message {
        case .binary:
            if !sentDraft { sentDraft = true; push(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"在线发言","sentence_type":0,"sentence_id":0,"speaker_id":-1,"start_time":0,"end_time":500}}"#) }
        case .text: push(#"{"code":0,"voice_id":"remote","final":1}"#)
        }
    }
    func sendFinal() { push(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"在线发言完成。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":0,"end_time":1000}}"#) }
    private func push(_ value: String) {
        if let waiter { self.waiter = nil; waiter.resume(returning: value) } else { pending.append(value) }
    }
    func receive() async throws -> String {
        if !pending.isEmpty { return pending.removeFirst() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func close() async { waiter?.resume(throwing: CancellationError()); waiter = nil }
}

@Test(.timeLimit(.minutes(1))) func recordingCanTranscribeSavedAudioThroughAnOnlineSpeakerStream() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: 0)])
    let session = RecordingSession(title: "录音对接在线说话人", mode: .online, capture: capture,
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive, speakerStreamFactory: FixtureOnlineSpeakerFactory())
    try await session.start()
    let stopped = await session.stop()
    let utterance = try #require(stopped.utterances.first { $0.text == "在线会议发言。" })
    #expect(stopped.phase == .review)
    #expect(utterance.source == .system && utterance.speaker.name == "说话人 1")
    #expect(try await archive.audioSamples(for: utterance, in: stopped.id).count == 16_000)
}

private struct FixtureOnlineSpeakerFactory: OnlineSpeakerConnectionFactory {
    func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection {
        OnlineSpeakerConnection(socket: EndToEndSpeakerSocket(), voiceID: "remote")
    }
}

@Test(.timeLimit(.minutes(1))) func aFailedOnlineSpeakerStreamPreservesAudioAndCreatesARetryableGap() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let packets = [AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: 0),
                   AudioPacket(samples: [Float](repeating: 0.3, count: 16_000), source: .system, start: 1)]
    let session = RecordingSession(title: "在线流中断", mode: .online, capture: FixtureCapture(packets: packets),
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive, speakerStreamFactory: FailedOnlineSpeakerFactory())
    try await session.start()
    let stopped = await session.stop()
    let issue = try #require(stopped.processingIssues?.first { $0.kind == .transcription })
    #expect(issue.source == .system && issue.start == 0 && issue.end == 2)
    let original = Utterance(text: "原音", start: 0, end: 2, source: .system, speaker: .unknown)
    let audio = try await archive.audioSamples(for: original, in: stopped.id)
    #expect(audio.count == 32_000 && audio.last == 0.3)
    let retried = try await archive.retryTranscription(issueID: issue.id, in: stopped.id, recognizer: FixtureRecognizer())
    #expect(retried.processingIssues?.contains { $0.id == issue.id } == false)
}

private struct FailedOnlineSpeakerFactory: OnlineSpeakerConnectionFactory {
    func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection { throw URLError(.cannotConnectToHost) }
}

@Test func aFailedOnlineStreamIsReportedWhileRecordingContinues() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = ControllableCapture()
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "会中网络中断", mode: .online, capture: capture,
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive, speakerStreamFactory: FailedOnlineSpeakerFactory())
    try await session.start()
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: 0))
    for _ in 0..<100 {
        if await session.errorMessage != nil { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await session.record.phase == .recording)
    #expect(await session.errorMessage?.contains("系统") == true)
    #expect(await session.errorMessage?.contains("录音") == true)
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.3, count: 16_000), source: .system, start: 1))
    let stopped = await session.stop()
    let issue = try #require(stopped.processingIssues?.first { $0.kind == .transcription })
    #expect(issue.start == 0 && issue.end == 2)
    let audio = Utterance(text: "原音", start: 0, end: 2, source: .system, speaker: .unknown)
    #expect(try await archive.audioSamples(for: audio, in: stopped.id).count == 32_000)
}

@Test(.timeLimit(.minutes(1))) func slowOnlineSpeakerServiceCannotAccumulateUnboundedAudioOrLoseRecording() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let packets = (0..<8).map { AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: Double($0)) }
    let session = RecordingSession(title: "在线服务积压", mode: .online, capture: FixtureCapture(packets: packets),
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive,
        speakerStreamFactory: NeverHandshakesFactory(), streamBufferPacketLimit: 1)
    try await session.start()
    let stopped = await session.stop()
    let issue = try #require(stopped.processingIssues?.first { $0.kind == .transcription })
    #expect(issue.start == 0 && issue.end == 8)
    let audio = Utterance(text: "原音", start: 0, end: 8, source: .system, speaker: .unknown)
    #expect(try await archive.audioSamples(for: audio, in: stopped.id).count == 128_000)
}

private struct NeverHandshakesFactory: OnlineSpeakerConnectionFactory {
    func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection {
        OnlineSpeakerConnection(socket: NeverHandshakesSocket(), voiceID: "remote")
    }
}

private actor NeverHandshakesSocket: OnlineSpeakerSocket {
    private var waiter: CheckedContinuation<String, Error>?
    private var closed = false
    func connect() async throws {}
    func send(_ message: OnlineSpeakerSocketMessage) async throws {}
    func receive() async throws -> String {
        if closed { throw CancellationError() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func close() async { closed = true; waiter?.resume(throwing: CancellationError()); waiter = nil }
}

@Test(.timeLimit(.minutes(1))) func aSilentSpeakerServiceCannotBlockFinishingTheMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let packet = AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: 0)
    let session = RecordingSession(title: "在线服务无响应", mode: .online, capture: FixtureCapture(packets: [packet]),
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive,
        speakerStreamFactory: NeverHandshakesFactory(), streamCompletionTimeout: 0.05)
    try await session.start()
    let stopped = await session.stop()
    #expect(stopped.phase == .review)
    #expect(stopped.processingIssues?.contains { $0.kind == .transcription && $0.end == 1 } == true)
    let audio = Utterance(text: "原音", start: 0, end: 1, source: .system, speaker: .unknown)
    #expect(try await archive.audioSamples(for: audio, in: stopped.id).count == 16_000)
}

@Test func anUnresponsiveStreamCannotDelayFinishingAfterItsDeadline() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let factory = CancellationIgnoringSpeakerFactory()
    let session = RecordingSession(title: "服务未响应取消", mode: .online, capture: capture,
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive,
        speakerStreamFactory: factory, streamCompletionTimeout: 0.05)
    try await session.start()
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: .system, start: 0))
    for _ in 0..<100 {
        if await factory.started { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await factory.started)
    let start = ContinuousClock.now
    let stopped = await session.stop()
    #expect(start.duration(to: .now) < .seconds(1))
    #expect(stopped.phase == .review)
    #expect(stopped.processingIssues?.contains { $0.kind == .transcription && $0.start == 0 && $0.end == 1 } == true)
    let audio = Utterance(text: "原音", start: 0, end: 1, source: .system, speaker: .unknown)
    #expect(try await archive.audioSamples(for: audio, in: stopped.id).count == 16_000)
}

private actor CancellationIgnoringSpeakerFactory: OnlineSpeakerConnectionFactory {
    private(set) var started = false
    private(set) var sources: Set<AudioSource> = []
    func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection {
        started = true
        sources.insert(source)
        await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { continuation.resume() }
        }
        throw URLError(.timedOut)
    }
}

@Test func bothOnlineSourcesShareTheSameFinishingDeadline() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let factory = CancellationIgnoringSpeakerFactory()
    let session = RecordingSession(title: "双音源收尾", mode: .online, capture: capture,
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: archive,
        speakerStreamFactory: factory, streamCompletionTimeout: 1)
    try await session.start()
    for source in [AudioSource.microphone, .system] {
        await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 16_000), source: source, start: 0))
    }
    for _ in 0..<100 {
        if await factory.sources.count == 2 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await factory.sources.count == 2)
    let start = ContinuousClock.now
    let stopped = await session.stop()
    #expect(start.duration(to: .now) < .milliseconds(1700))
    #expect(stopped.phase == .review)
    #expect(Set((stopped.processingIssues ?? []).filter { $0.kind == .transcription }.map(\.source)) == [.microphone, .system])
    for source in [AudioSource.microphone, .system] {
        let clip = Utterance(text: "原音", start: 0, end: 1, source: source, speaker: .unknown)
        #expect(try await archive.audioSamples(for: clip, in: stopped.id).count == 16_000)
    }
}

@Test func anUnconfiguredOnlineSpeakerServiceDoesNotStartCapture() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = CaptureStartCounter()
    let session = RecordingSession(title: "未配置说话人服务", mode: .online, capture: capture,
        recognizer: PreparationGateRecognizerForEmptySpeech(), archive: try MeetingArchive(directory: root), speakerStreamFactory: UnconfiguredSpeakerFactory())
    await #expect(throws: UnconfiguredSpeakerFactory.Error.missingCredentials) { try await session.start() }
    #expect(await capture.starts == 0)
    #expect(await session.preparationStage == .failed)
}

private struct UnconfiguredSpeakerFactory: OnlineSpeakerConnectionFactory {
    enum Error: Swift.Error { case missingCredentials }
    func prepare() async throws { throw Error.missingCredentials }
    func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection { throw Error.missingCredentials }
}

private actor CaptureStartCounter: AudioCapturing {
    private(set) var starts = 0
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        starts += 1
        return AsyncThrowingStream { $0.finish() }
    }
    func stop() async {}
}

@Test(.timeLimit(.minutes(1))) func aSpeakerStreamRejectsGapsRatherThanMisaligningMeetingTime() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = RecordingSession(title: "音频缺口", mode: .online, capture: ControllableCapture(), recognizer: PreparationGateRecognizerForEmptySpeech(), archive: try MeetingArchive(directory: root))
    try await session.start()
    let connection = OnlineSpeakerConnection(socket: EndToEndSpeakerSocket(), voiceID: "remote")
    let (packets, continuation) = AsyncStream<AudioPacket>.makeStream()
    continuation.yield(AudioPacket(samples: [0.1], source: .system, start: 3))
    continuation.finish()
    await #expect(throws: OnlineSpeakerRecordingBridge.BridgeError.discontinuousAudio) {
        try await OnlineSpeakerRecordingBridge.run(connection: connection, session: session, source: .system, start: 0, packets: packets)
    }
    #expect(await session.record.utterances.isEmpty)
    _ = await session.stop()
}

@Test func aStreamedResultCannotReferenceAudioThatHasNotBeenSaved() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = RecordingSession(title: "音频范围校验", mode: .online, capture: ControllableCapture(), recognizer: PreparationGateRecognizerForEmptySpeech(), archive: try MeetingArchive(directory: root))
    try await session.start()
    let id = try await session.beginStreamingTranscript(source: .system, at: 0)
    var stream = OnlineSpeakerStream()
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"尚无原音。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":0,"end_time":1000}}"#.utf8))
    await #expect(throws: WorkspaceError.invalidUtterance) { try await session.applyStreamingTranscript(stream.sentences, for: id) }
    #expect(await session.record.utterances.isEmpty)
    _ = await session.stop()
}

@Test(.timeLimit(.minutes(1))) func longerAudioContextRevisesEarlierSpeechWithoutChangingItsIdentityOrRepeatingIt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let session = RecordingSession(title: "连续上下文", mode: .online, capture: capture, recognizer: ContextualRecognizer(), archive: archive)
    try await session.start()
    let updates = await session.updates()
    let draft = Task { () -> MeetingRecord? in
        for await record in updates where !record.utterances.isEmpty { return record }
        return nil
    }
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0))
    let first = try #require(await draft.value?.utterances.first)
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 80_000), source: .microphone, start: 6))
    let stopped = await session.stop()
    #expect(stopped.utterances.map(\.text) == ["安排是十二月四日验收", "测试结果十二月三日提供"])
    #expect(stopped.utterances.first?.id == first.id)
    #expect(stopped.utterances.map(\.start) == [0, 6])
    let reopened = try await archive.load(stopped.id)
    #expect(reopened.utterances.map(\.id) == stopped.utterances.map(\.id))
    let tail = try #require(reopened.utterances.last)
    #expect(try await archive.audioSamples(for: tail, in: stopped.id).first == 0.2)
}

private actor ControllableCapture: AudioCapturing {
    var output: AsyncThrowingStream<AudioPacket, Error>.Continuation?
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        let (stream, continuation) = AsyncThrowingStream<AudioPacket, Error>.makeStream()
        output = continuation; return stream
    }
    func emit(_ packet: AudioPacket) { output?.yield(packet) }
    func stop() async { output?.finish() }
}

private actor ContextualRecognizer: SpeechRecognizing {
    let contextLookback: TimeInterval = 24
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        if samples.count < 176_000 { return [RecognizedSpeech(text: "安排是十二月四日上线", start: 0, end: 4)] }
        return [RecognizedSpeech(text: "安排是十二月四日验收", start: 0, end: 4), RecognizedSpeech(text: "测试结果十二月三日提供", start: 6, end: 11)]
    }
}

@Test(.timeLimit(.minutes(1))) func contextReflowKeepsReplacedSpeechAsEvidenceWithoutLeavingDuplicateActiveRows() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let session = RecordingSession(title: "片段重排", mode: .online, capture: capture, recognizer: ReflowRecognizer(), archive: archive)
    try await session.start()
    let stream = await session.updates()
    let observed = Task { () -> [Utterance] in
        for await record in stream where record.utterances.count == 2 { return record.utterances }
        return []
    }
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0))
    let first = await observed.value
    #expect(first.count == 2)
    await capture.emit(AudioPacket(samples: [Float](repeating: 0.2, count: 80_000), source: .microphone, start: 6))
    let stopped = await session.stop()
    let reopened = try await archive.load(stopped.id)
    #expect(reopened.utterances.map(\.text) == ["四日验收、七日上线，三日提供测试结果"])
    #expect(reopened.utterances.first?.id == first.first?.id)
    let former = try #require(first.last)
    let oldEvidence = reopened.speechEvidence(for: former.id, textAtGeneration: former.text)
    #expect(oldEvidence.status == .superseded)
    #expect(oldEvidence.utterance?.text == "七日上线")
    let firstEvidence = reopened.speechEvidence(for: first[0].id, textAtGeneration: first[0].text)
    #expect(firstEvidence.status == .revised)
    #expect(firstEvidence.utterance?.end == 3)
    let original = try #require(oldEvidence.utterance)
    #expect(try await archive.audioSamples(for: original, in: stopped.id).first == 0.1)
}

private actor ReflowRecognizer: SpeechRecognizing {
    let contextLookback: TimeInterval = 24
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        if samples.count < 176_000 {
            return [RecognizedSpeech(text: "四日验收", start: 0, end: 3), RecognizedSpeech(text: "七日上线", start: 3, end: 6)]
        }
        return [RecognizedSpeech(text: "四日验收、七日上线，三日提供测试结果", start: 0, end: 11)]
    }
}

@Test func rollingContextPreservesWordsAtItsLeftEdgeWithoutRepeatingTheEarlierSpeech() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let packets = (0..<36).map { second in
        AudioPacket(samples: [Float](repeating: 0.1 + Float(second) / 100, count: 16_000), source: .microphone, start: Double(second))
    }
    let session = RecordingSession(title: "上下文滚动边界", mode: .online, capture: FixtureCapture(packets: packets),
                                   recognizer: MarkedWordsRecognizer(), archive: try MeetingArchive(directory: root))
    try await session.start()
    let stopped = await session.stop()
    let words = stopped.utterances.flatMap { $0.text.split(separator: " ").map(String.init) }
    #expect(words == (0..<36).map { "片\($0)" })
    #expect(stopped.utterances.first?.start == 0)
    #expect(stopped.utterances.last?.end == 36)
}

private actor MarkedWordsRecognizer: SpeechRecognizing {
    let contextLookback: TimeInterval = 24
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        var words: [RecognizedWord] = []
        for frame in stride(from: 0, to: samples.count, by: 16_000) {
            let marker = Int(((samples[frame] - 0.1) * 100).rounded())
            let time = Double(frame) / 16_000
            words.append(RecognizedWord(text: "片\(marker) ", start: time, end: time + 1))
        }
        return [RecognizedSpeech(text: words.map(\.text).joined(), start: 0, end: Double(samples.count) / 16_000, words: words)]
    }
}

@Test(.timeLimit(.minutes(1))) func aRecognitionBacklogCatchesUpWithoutRepeatedlyProcessingEveryOldContextWindow() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let packets = (0..<120).map { second in
        AudioPacket(samples: [Float](repeating: 0.1 + Float(second) / 100, count: 16_000), source: .microphone, start: Double(second))
    }
    let model = BackloggedMarkedWordsRecognizer()
    let session = RecordingSession(title: "识别积压追赶", mode: .online, capture: FixtureCapture(packets: packets), recognizer: model, archive: archive)
    try await session.start()
    await model.firstGate.waitUntilStarted()
    await session.stopCapture()
    await model.firstGate.release()
    let stopped = await session.stop()
    let words = stopped.utterances.flatMap { $0.text.split(separator: " ").map(String.init) }
    #expect(words == (0..<120).map { "片\($0)" })
    let sizes = await model.inputSizes
    #expect(sizes.count <= 7)
    #expect(sizes.allSatisfy { $0 <= 480_000 })
    #expect(sizes.reduce(0, +) <= 180 * 16_000, "实际输入帧数：\(sizes)")
    let fullAudio = Utterance(text: "完整原音", start: 0, end: 120, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: fullAudio, in: stopped.id).count == 1_920_000)
    #expect(stopped.phase == .review)
}

@Test(.timeLimit(.minutes(1))) func aBacklogWithAnEarlyEighteenSecondWindowAvoidsRepeatingTheTail() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let capture = ControllableCapture()
    let model = BackloggedMarkedWordsRecognizer()
    let session = RecordingSession(title: "固定积压边界", mode: .online, capture: capture, recognizer: model, archive: archive)
    try await session.start()
    let samples = (0..<120).flatMap { second in [Float](repeating: 0.1 + Float(second) / 100, count: 16_000) }
    await capture.emit(AudioPacket(samples: Array(samples[0..<288_000]), source: .microphone, start: 0))
    await model.firstGate.waitUntilStarted()
    await capture.emit(AudioPacket(samples: Array(samples[288_000...]), source: .microphone, start: 18))
    await session.stopCapture()
    await model.firstGate.release()
    let stopped = await session.stop()
    let words = stopped.utterances.flatMap { $0.text.split(separator: " ").map(String.init) }
    let expected = (0..<120).map { "片\($0)" }
    #expect(words == expected)
    let sizes = await model.inputSizes
    #expect(sizes.reduce(0, +) <= 180 * 16_000, "实际输入帧数：\(sizes)")
}

private actor BackloggedMarkedWordsRecognizer: SpeechRecognizing {
    let contextLookback: TimeInterval = 24
    let firstGate = GatedRecognizer()
    let marked = MarkedWordsRecognizer()
    var inputSizes: [Int] = []
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        inputSizes.append(samples.count)
        if inputSizes.count == 1 { _ = try await firstGate.recognize([]) }
        return try await marked.recognize(samples)
    }
}

@Test func speechClipsPreferClauseBoundariesInsteadOfSplittingAQuestionLeadIn() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = RecordingSession(title: "语义片段", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 180_800), source: .microphone, start: 0)]),
        recognizer: ClauseRecognizer(), archive: try MeetingArchive(directory: root))
    try await session.start()
    let record = await session.stop()
    #expect(record.utterances.map(\.text) == ["安排是十二月四日验收，", "十二月七日上线，", "测试结果在十二月三日提供，", "是否提前发布，", "需要再与客户确认。"])
    let question = try #require(record.utterances.first { $0.text == "是否提前发布，" })
    #expect(question.start == 6.5)
    #expect(question.end == 9.2)
}

private actor ClauseRecognizer: SpeechRecognizing {
    let contextLookback: TimeInterval = 24
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        let words = [
            RecognizedWord(text: "安排是", start: 0, end: 0.5),
            RecognizedWord(text: "十二月四日验收，", start: 0.5, end: 2.3),
            RecognizedWord(text: "十二月七日上线，", start: 2.4, end: 4.2),
            RecognizedWord(text: "测试结果在十二月三日提供，", start: 4.3, end: 6.4),
            RecognizedWord(text: "是否", start: 6.5, end: 7.9),
            RecognizedWord(text: "提前发布，", start: 7.9, end: 9.2),
            RecognizedWord(text: "需要再与客户确认。", start: 9.3, end: 11.2)
        ].filter { $0.end <= Double(samples.count) / 16_000 }
        guard let last = words.last else { return [] }
        return [RecognizedSpeech(text: words.map(\.text).joined(), start: 0, end: last.end, words: words)]
    }
}

@Test(.timeLimit(.minutes(1))) func aFailedSaveRemainsUnsavedAndCanBeRetriedWithoutLosingRecognizedSpeech() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("meetings")
    let backup = root.appendingPathComponent("backup")
    let archive = try MeetingArchive(directory: folder)
    let model = GatedSavedSpeechRecognizer()
    let session = RecordingSession(title: "保存重试", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 32_000), source: .microphone, start: 0)]),
        recognizer: model, archive: archive)
    try await session.start()
    await model.waitUntilStarted()
    try FileManager.default.moveItem(at: folder, to: backup)
    try Data("暂时不能写入".utf8).write(to: folder)
    await model.release()
    let stopped = await session.stop()
    #expect(stopped.utterances.map(\.text) == ["已识别但尚未保存"])
    #expect(stopped.processingIssues?.contains { $0.kind == .transcription } != true)
    var failed = false
    if case .failed(let message) = await session.saveState { failed = message.contains("保存") }
    #expect(failed)
    try FileManager.default.removeItem(at: folder)
    try FileManager.default.moveItem(at: backup, to: folder)
    try await session.retrySaving()
    #expect(await session.saveState == .saved)
    let reopened = try await MeetingArchive(directory: folder).load(stopped.id)
    #expect(reopened.phase == .review)
    #expect(reopened.utterances.map(\.text) == ["已识别但尚未保存"])
}

private actor GatedSavedSpeechRecognizer: SpeechRecognizing {
    var pending: CheckedContinuation<Void, Never>?
    var waiters: [CheckedContinuation<Void, Never>] = []
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        await withCheckedContinuation { continuation in
            pending = continuation
            waiters.forEach { $0.resume() }; waiters = []
        }
        return [RecognizedSpeech(text: "已识别但尚未保存", start: 0, end: 2)]
    }
    func waitUntilStarted() async { if pending == nil { await withCheckedContinuation { waiters.append($0) } } }
    func release() { pending?.resume(); pending = nil }
}

@Test func aFailedTranscriptionRangeSurvivesReopeningWhileLaterSpeechAndOriginalAudioAreSaved() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "部分转录失败", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 176_000), source: .microphone, start: 0)]),
        recognizer: RecoveringRecognizer(), archive: archive)
    try await session.start()
    let stopped = await session.stop()
    let reopened = try await MeetingArchive(directory: root).load(stopped.id)
    #expect(reopened.phase == .review)
    #expect(reopened.utterances.map(\.text) == ["后续转录成功"])
    let issue = try #require(reopened.processingIssues?.first)
    #expect(issue.kind == .transcription)
    #expect(issue.source == .microphone)
    #expect(issue.start == 0)
    #expect(issue.end == 6)
    #expect(!issue.message.isEmpty)
    let clip = Utterance(text: "失败区间原音", start: 0, end: 6, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: clip, in: stopped.id).count == 96_000)
}

private actor RecoveringRecognizer: SpeechRecognizing {
    var first = true
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        if first { first = false; throw CocoaError(.coderReadCorrupt) }
        return [RecognizedSpeech(text: "后续转录成功", start: 0, end: 2)]
    }
}

@Test func anUnexpectedCaptureFailureLeavesAWarningInTheReopenedMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "录制中断", mode: .online, capture: BrokenStreamCapture(), recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let stopped = await session.stop()
    let reopened = try await MeetingArchive(directory: root).load(stopped.id)
    #expect(reopened.phase == .review)
    #expect(reopened.failureMessage?.contains("提前中止") == true)
    #expect(reopened.utterances.map(\.text) == ["麦克风内容"])
    let clip = Utterance(text: "中断前的原音", start: 0, end: 1, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: clip, in: stopped.id).count == 16_000)
}

private struct BrokenStreamCapture: AudioCapturing {
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(AudioPacket(samples: [Float](repeating: 0.1, count: 32_000), source: .microphone, start: 0))
            continuation.finish(throwing: CocoaError(.fileReadUnknown))
        }
    }
    func stop() async {}
}

@Test func meetingTimestampsUseTheAudioCaptureOrigin() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = Date(timeIntervalSince1970: 1_700_000_000)
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(title: "采集时钟", mode: .online, capture: DatedCapture(origin: origin), recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let record = await session.stop()
    #expect(record.startedAt == origin)
    #expect(try await archive.load(record.id).startedAt == origin)
    #expect(record.utterances.first?.start == 0)
}

private struct DatedCapture: AudioCapturing {
    let origin: Date
    func recordingOrigin() async -> Date? { origin }
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(AudioPacket(samples: [Float](repeating: 0.1, count: 32_000), source: .microphone, start: 0))
            continuation.finish()
        }
    }
    func stop() async {}
}

actor ScriptedRecognizer: SpeechRecognizing {
    private var outputs: [[RecognizedSpeech]]
    init(_ outputs: [[RecognizedSpeech]]) { self.outputs = outputs }
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        outputs.isEmpty ? [] : outputs.removeFirst()
    }
}

actor GatedRecognizer: SpeechRecognizing {
    private var started = false
    private var released = false
    private var observers: [CheckedContinuation<Void, Never>] = []
    private var response: CheckedContinuation<[RecognizedSpeech], Never>?

    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        started = true
        observers.forEach { $0.resume() }
        observers.removeAll()
        if released { return [] }
        return await withCheckedContinuation { response = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func release() {
        released = true
        response?.resume(returning: [])
        response = nil
    }
}

@Test(.timeLimit(.minutes(1))) func preparingToQuitStopsCaptureAndSavesARecoverableDraftWithoutWaitingForInference() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let model = GatedRecognizer()
    let capture = TerminationFixtureCapture()
    let session = RecordingSession(title: "退出前保存", mode: .inPerson, capture: capture, recognizer: model, archive: archive)
    try await session.start()
    await model.waitUntilStarted()
    let checkpoint = try await session.prepareForTermination()
    #expect(await capture.isStopped)
    #expect(checkpoint.phase == .finishing)
    #expect(await session.saveState == .saved)
    let reopened = try MeetingArchive(directory: root)
    let saved = try await reopened.load(checkpoint.id)
    #expect(saved.phase == .finishing)
    let recovered = try await reopened.recover(checkpoint.id)
    #expect(recovered.phase == .review)
    let pending = try #require(recovered.processingIssues?.first)
    #expect(pending.source == .microphone && pending.start == 0 && pending.end == 6)
    let speech = Utterance(text: "尚未转录的原音", start: 0, end: 6, source: .microphone, speaker: .you)
    #expect(try await reopened.audioSamples(for: speech, in: saved.id).count == 96_000)
    await model.release()
    _ = await session.stop()
}

private actor TerminationFixtureCapture: AudioCapturing {
    var isStopped = false
    var continuation: AsyncThrowingStream<AudioPacket, Error>.Continuation?
    func start(mode: MeetingScribeCore.MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        let (stream, continuation) = AsyncThrowingStream<AudioPacket, Error>.makeStream()
        self.continuation = continuation
        continuation.yield(AudioPacket(samples: [Float](repeating: 0.2, count: 96_000), source: .microphone, start: 0))
        return stream
    }
    func stop() async { isStopped = true; continuation?.finish(); continuation = nil }
}

actor PreparingRecognizer: SpeechRecognizing {
    private var preparing = false
    private var observers: [CheckedContinuation<Void, Never>] = []
    private var prepared: CheckedContinuation<Void, Never>?
    func prepare() async throws {
        preparing = true
        observers.forEach { $0.resume() }
        observers.removeAll()
        await withCheckedContinuation { prepared = $0 }
    }
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] { [] }
    func waitUntilPreparing() async {
        if preparing { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func release() { prepared?.resume(); prepared = nil }
}

actor LiveCapture: AudioCapturing {
    private var continuation: AsyncThrowingStream<AudioPacket, Error>.Continuation?
    private(set) var isRunning = false
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        isRunning = true
        let (stream, continuation) = AsyncThrowingStream<AudioPacket, Error>.makeStream()
        self.continuation = continuation
        return stream
    }
    func stop() async {
        isRunning = false
        continuation?.finish()
        continuation = nil
    }
}

actor FailingCapture: AudioCapturing {
    private(set) var isRunning = false
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        isRunning = true
        throw CocoaError(.fileReadNoPermission)
    }
    func stop() async { isRunning = false }
}

actor PreparingCapture: AudioCapturing {
    private var starting = false
    private var observers: [CheckedContinuation<Void, Never>] = []
    private var permission: CheckedContinuation<Void, Never>?
    func start(mode: MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        starting = true
        observers.forEach { $0.resume() }
        observers.removeAll()
        await withCheckedContinuation { permission = $0 }
        return AsyncThrowingStream { $0.finish() }
    }
    func stop() async {}
    func waitUntilStarting() async {
        if starting { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func release() { permission?.resume(); permission = nil }
}

@Test func recordingStopsWithBothSourcesTranscribedAndSaved() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let capture = FixtureCapture(packets: [
        AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0),
        AudioPacket(samples: [Float](repeating: 0.2, count: 96_000), source: .system, start: 0)
    ])
    let session = RecordingSession(title: "线上会议", mode: .online, capture: capture, recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let stopped = await session.stop()
    #expect(stopped.phase == .review)
    #expect(stopped.utterances.map(\.text) == ["麦克风内容", "远端内容"])
    let restored = try await archive.load(stopped.id)
    #expect(restored.utterances.count == 2)
    let remote = try #require(restored.utterances.first { $0.source == .system })
    let audio = try await archive.audioSamples(for: remote, in: stopped.id)
    #expect(audio.first == 0.2)
}

@Test func missingAudioBetweenPacketsIsVisibleAfterReopeningTheMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let packets = [
        AudioPacket(samples: [Float](repeating: 0.1, count: 16_000), source: .microphone, start: 0),
        AudioPacket(samples: [Float](repeating: 0.3, count: 16_000), source: .microphone, start: 2),
        AudioPacket(samples: [Float](repeating: 0.2, count: 48_000), source: .system, start: 0)
    ]
    let session = RecordingSession(title: "采集数据间断", mode: .online, capture: FixtureCapture(packets: packets), recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let stopped = await session.stop()
    let restored = try await archive.load(stopped.id)
    let gap = try #require(restored.sourceIssues?.first { $0.source == .microphone })
    #expect(gap.start == 1 && gap.end == 2)
    #expect(gap.message.contains("可能"))
    #expect(restored.sourceIssues?.contains { $0.source == .system } == false)
    let audio = Utterance(text: "原音", start: 0, end: 3, source: .microphone, speaker: .you)
    let saved = try await archive.audioSamples(for: audio, in: stopped.id)
    #expect(saved[0] == 0.1 && saved[16_000] == 0 && saved[32_000] == 0.3)
}

@Test(.timeLimit(.minutes(1))) func stoppingCaptureSavesAudioWhileTranscriptionIsStillBusy() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let model = GatedRecognizer()
    let capture = FixtureCapture(packets: [
        AudioPacket(samples: [Float](repeating: 0.1, count: 96_000), source: .microphone, start: 0),
        AudioPacket(samples: [Float](repeating: 0.2, count: 96_000), source: .system, start: 0)
    ])
    let session = RecordingSession(title: "缓慢模型", mode: .online, capture: capture, recognizer: model, archive: archive)
    try await session.start()
    await model.waitUntilStarted()
    await session.stopCapture()
    let record = await session.record
    let utterance = Utterance(text: "原始远端音频", start: 0, end: 1, source: .system, speaker: .remote)
    let audio = try? await archive.audioSamples(for: utterance, in: record.id)
    await model.release()
    _ = await session.stop()
    #expect(audio?.first == 0.2)
}

@Test func continuousSpeechIsWindowedAcrossCapturePackets() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let capture = FixtureCapture(packets: [0.0, 2.0, 4.0].map {
        AudioPacket(samples: [Float](repeating: 0.1, count: 32_000), source: .microphone, start: $0)
    })
    let session = RecordingSession(title: "连续发言", mode: .online, capture: capture, recognizer: FixtureRecognizer(), archive: archive)
    try await session.start()
    let stopped = await session.stop()
    #expect(stopped.utterances.map(\.text) == ["麦克风内容"])
}

@Test func aRecognizerWithoutWordTimestampsReceivesEachAudioFrameOnlyOnce() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let samples = (0..<12).flatMap { second in [Float](repeating: Float(second + 1) / 20, count: 16_000) }
    let recognizer = NonOverlappingRecognizer()
    let session = RecordingSession(title: "在线分段", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: samples, source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive)
    try await session.start()
    _ = await session.stop()
    let windows = await recognizer.windows
    #expect(windows.count == 1)
    #expect(windows.flatMap { $0 } == samples)
}

@Test func onlineTranscriptionClosesWindowsAtNaturalPauses() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    var samples = [Float](repeating: 0.2, count: 224_000)
    for index in 104_000..<116_800 { samples[index] = 0.0001 }
    let recognizer = NonOverlappingRecognizer()
    let session = RecordingSession(title: "停顿分段", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: samples, source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive)
    try await session.start()
    _ = await session.stop()
    let windows = await recognizer.windows
    #expect(windows.count == 2)
    #expect(windows[0].count == 106_800)
    #expect(windows[1].count == 117_200)
    #expect(Array(windows.joined()) == samples)
}

@Test func onlineTranscriptionDoesNotSendLongSilenceToTheRecognizer() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let recognizer = NonOverlappingRecognizer()
    let session = RecordingSession(title: "长静音", mode: .online,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0, count: 480_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: archive)
    try await session.start()
    let stopped = await session.stop()
    #expect(await recognizer.windows.isEmpty)
    #expect(stopped.utterances.isEmpty)
    #expect(stopped.processingIssues?.isEmpty != false)
}

private actor NonOverlappingRecognizer: SpeechRecognizing {
    let requiresNonOverlappingWindows = true
    var windows: [[Float]] = []
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        windows.append(samples)
        return []
    }
}

@Test func overlappingRecognitionWindowsDoNotRepeatTheSameSpeech() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let capture = FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.1, count: 192_000), source: .microphone, start: 0)])
    let model = ScriptedRecognizer([
        [RecognizedSpeech(text: "跨窗口的同一句", start: 5.2, end: 5.8)],
        [RecognizedSpeech(text: "跨窗口的同一句", start: 0.2, end: 0.8), RecognizedSpeech(text: "后续新句", start: 1.2, end: 1.9)],
        []
    ])
    let session = RecordingSession(title: "重叠窗口", mode: .online, capture: capture, recognizer: model, archive: archive)
    try await session.start()
    let stopped = await session.stop()
    #expect(stopped.utterances.map(\.text) == ["跨窗口的同一句", "后续新句"])
}

@Test(.timeLimit(.minutes(1))) func cancellingModelPreparationCannotStartCaptureLater() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = PreparingRecognizer()
    let capture = LiveCapture()
    let session = RecordingSession(title: "取消启动", mode: .online, capture: capture, recognizer: model, archive: try MeetingArchive(directory: directory))
    let starting = Task { try await session.start() }
    await model.waitUntilPreparing()
    await session.cancel()
    await model.release()
    let result = await starting.result
    var wasCancelled = false
    if case .failure(let error) = result { wasCancelled = error is CancellationError }
    let wasRunning = await capture.isRunning
    await capture.stop()
    #expect(wasCancelled)
    #expect(!wasRunning)
    #expect(await session.record.phase == .cancelled)
}

@Test func aPartiallyStartedCaptureIsReleasedWhenStartupFails() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let capture = FailingCapture()
    let session = RecordingSession(title: "音源启动失败", mode: .online, capture: capture, recognizer: FixtureRecognizer(), archive: try MeetingArchive(directory: directory))
    do { try await session.start(); Issue.record("音源启动应失败") }
    catch {}
    let wasRunning = await capture.isRunning
    await capture.stop()
    #expect(!wasRunning)
    #expect(await session.record.phase == .failed)
}

@Test func silentRecordingDoesNotProduceInventedSpeech() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let capture = FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0, count: 96_000), source: .microphone, start: 0)])
    let session = RecordingSession(title: "静音", mode: .inPerson, capture: capture, recognizer: FixtureRecognizer(), archive: try MeetingArchive(directory: directory))
    try await session.start()
    let stopped = await session.stop()
    #expect(stopped.utterances.isEmpty)
}

@Test(.timeLimit(.minutes(1))) func observersSeePreparationRecordingAndFinalReview() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let session = RecordingSession(title: "状态反馈", mode: .online, capture: FixtureCapture(packets: []), recognizer: FixtureRecognizer(), archive: try MeetingArchive(directory: directory))
    let updates = await session.updates()
    let observation = Task { () -> [MeetingPhase] in
        var phases: [MeetingPhase] = []
        for await record in updates { phases.append(record.phase) }
        return phases
    }
    try await session.start()
    _ = await session.stop()
    let phases = await observation.value
    #expect(phases.contains(.loading))
    #expect(phases.contains(.recording))
    #expect(phases.last == .review)
}

@Test(.timeLimit(.minutes(1))) func waitingForDevicePermissionIsNotShownAsRecording() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let capture = PreparingCapture()
    let session = RecordingSession(title: "等待权限", mode: .online, capture: capture, recognizer: FixtureRecognizer(), archive: try MeetingArchive(directory: directory))
    let starting = Task { try await session.start() }
    await capture.waitUntilStarting()
    let pending = await session.record.phase
    await capture.release()
    try await starting.value
    _ = await session.stop()
    #expect(pending == .loading)
}

@Test func recordingSessionCapturesPreMeetingBackgroundAndGoalsInTheSavedRecord() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let session = RecordingSession(
        title: "项目周会", mode: .online,
        capture: FixtureCapture(packets: []), recognizer: FixtureRecognizer(), archive: archive,
        background: "客户上周提出月底前完成验收。",
        goals: "确定验收负责人和最终交付日期。"
    )
    try await session.start()
    let record = await session.stop()
    let restored = try await MeetingArchive(directory: root).load(record.id)
    #expect(restored.background == "客户上周提出月底前完成验收。")
    #expect(restored.goals == "确定验收负责人和最终交付日期。")
}
