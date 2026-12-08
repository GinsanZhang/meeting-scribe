import Foundation
import Testing
import MeetingScribeCore

@Test func realtimeSpeakerPacerDoesNotBurstConsecutiveAudioPackets() async throws {
    let pacer = RealtimeSpeakerPacer()
    let clock = ContinuousClock()
    let started = clock.now
    try await pacer.waitBeforeSending(sampleCount: 320)
    try await pacer.waitBeforeSending(sampleCount: 320)
    #expect(started.duration(to: clock.now) >= .milliseconds(15))
}

@Test func repeatedSpeakerSnapshotsPublishOnlyNewOrChangedSentences() throws {
    var stream = OnlineSpeakerStream(expectedVoiceID: "remote")
    let first = #"{"code":0,"voice_id":"remote","sentences":{"sentence_list":[{"sentence_id":0,"sentence_type":1,"speaker_id":0,"sentence":"第一句","start_time":0,"end_time":1000},{"sentence_id":1,"sentence_type":0,"speaker_id":-1,"sentence":"第二","start_time":1000,"end_time":2000}]}}"#
    try stream.receive(Data(first.utf8))
    #expect(stream.changedSentences.count == 2)
    try stream.receive(Data(first.utf8))
    #expect(stream.changedSentences.isEmpty)
    let update = #"{"code":0,"voice_id":"remote","sentences":{"sentence_list":[{"sentence_id":0,"sentence_type":1,"speaker_id":0,"sentence":"第一句","start_time":0,"end_time":1000},{"sentence_id":1,"sentence_type":1,"speaker_id":1,"sentence":"第二句","start_time":1000,"end_time":2000}]}}"#
    try stream.receive(Data(update.utf8))
    #expect(stream.sentences.count == 2)
    #expect(stream.changedSentences.map(\.text) == ["第二句"])
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","final":1}"#.utf8))
    #expect(stream.changedSentences.isEmpty)
}

@Test func tencentV2SentenceListsProduceMultipleTimeAlignedSpeakers() throws {
    var stream = OnlineSpeakerStream(expectedVoiceID: "remote")
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"voice_text_str":"甲乙","sentence_list":[{"sentence_id":0,"sentence_type":1,"speaker_id":0,"sentence":"甲发言。","start_time":1200,"end_time":3800},{"sentence_id":1,"sentence_type":0,"speaker_id":-1,"sentence":"乙发言","start_time":4000,"end_time":5100}]}}"#.utf8))
    #expect(stream.sentences.count == 2)
    #expect(stream.sentences[0].text == "甲发言。")
    #expect(stream.sentences[0].start == 1.2 && stream.sentences[0].end == 3.8)
    #expect(stream.sentences[1].speakerID == nil && !stream.sentences[1].isFinal)
    try stream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"sentence_list":[{"sentence_id":1,"sentence_type":1,"speaker_id":1,"sentence":"乙发言。","start_time":4000,"end_time":5200}]}}"#.utf8))
    #expect(stream.sentences.count == 2)
    #expect(stream.sentences[1].speakerID == 1 && stream.sentences[1].isFinal)
}

@Test func tencentSpeakerFactoryChecksCredentialsBeforeAnyConnection() async {
    let factory = TencentSpeakerConnectionFactory {
        TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "")
    }
    await #expect(throws: TencentSpeakerConnectionFactory.ConfigurationError.missingCredentials) { try await factory.prepare() }
}

@Test func streamingSentencesKeepSeparateSourcesAndMeetingAudioTimes() throws {
    var meeting = MeetingWorkspace(title: "双音源流", mode: .online)
    try meeting.start(at: Date(timeIntervalSince1970: 1000))
    var remoteStream = OnlineSpeakerStream()
    var microphoneStream = OnlineSpeakerStream()
    try remoteStream.receive(Data(#"{"code":0,"voice_id":"remote","sentences":{"sentence":"远端发言。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":1000,"end_time":2000}}"#.utf8))
    try microphoneStream.receive(Data(#"{"code":0,"voice_id":"mic","sentences":{"sentence":"本地发言。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":1000,"end_time":2000}}"#.utf8))
    var remote = StreamingTranscriptIntegrator(source: .system, streamStart: 10, mode: .online)
    var microphone = StreamingTranscriptIntegrator(source: .microphone, streamStart: 0, mode: .online)
    try remote.apply(remoteStream.sentences, to: &meeting)
    try microphone.apply(microphoneStream.sentences, to: &meeting)
    #expect(meeting.record.utterances.count == 2)
    let first = try #require(meeting.record.utterances.first { $0.source == .microphone })
    let second = try #require(meeting.record.utterances.first { $0.source == .system })
    #expect(first.start == 1 && first.end == 2 && first.speaker == .you)
    #expect(second.start == 11 && second.end == 12)
    #expect(second.speaker != .you && second.speaker != .unknown)
    try remote.apply(remoteStream.sentences, to: &meeting)
    #expect(meeting.record.utterances.count == 2)
}

@Test func streamingRevisionsPreserveManuallyCorrectedTextAndSpeaker() throws {
    var meeting = MeetingWorkspace(title: "保留人工修正", mode: .inPerson)
    try meeting.start(at: Date())
    var stream = OnlineSpeakerStream()
    var integrator = StreamingTranscriptIntegrator(source: .microphone, streamStart: 0, mode: .inPerson)
    try stream.receive(Data(#"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"原始文字","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":0,"end_time":1000}}"#.utf8))
    try integrator.apply(stream.sentences, to: &meeting)
    var edited = try #require(meeting.record.utterances.first)
    edited.text = "人工修正文字"
    edited.speaker = SpeakerIdentity(id: "contact-1", name: "张三")
    try meeting.append(edited)
    for text in ["模型修正一", "模型修正二"] {
        let json = "{\"code\":0,\"voice_id\":\"stream-1\",\"sentences\":{\"sentence\":\"\(text)\",\"sentence_type\":1,\"sentence_id\":0,\"speaker_id\":1,\"start_time\":0,\"end_time\":1200}}"
        try stream.receive(Data(json.utf8))
        try integrator.apply(stream.sentences, to: &meeting)
    }
    #expect(meeting.record.utterances.count == 1)
    #expect(meeting.record.utterances.first?.text == "人工修正文字")
    #expect(meeting.record.utterances.first?.speaker.name == "张三")
}

@Test func onlineSpeakerConnectionSendsAudioAfterHandshakeAndFinishesTheStream() async throws {
    let socket = SpeakerSocketFixture(messages: [
        #"{"code":0,"message":"success","voice_id":"stream-1"}"#,
        #"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"预算","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":200}}"#
    ])
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "stream-1")
    try await connection.start()
    try await connection.send(samples: [0, 0.5, -1])
    let transcript = try await connection.receive()
    #expect(transcript.first?.text == "预算")
    #expect(transcript.first?.speakerID == 1)
    try await connection.finishSending()
    let sent = await socket.sent
    #expect(sent == [.binary(Data([0, 0, 0, 64, 0, 128])), .text(#"{"type":"end"}"#)])
}

private actor SpeakerSocketFixture: OnlineSpeakerSocket {
    var messages: [String]
    var sent: [OnlineSpeakerSocketMessage] = []
    init(messages: [String]) { self.messages = messages }
    func connect() async throws {}
    func send(_ message: OnlineSpeakerSocketMessage) async throws { sent.append(message) }
    func receive() async throws -> String {
        guard !messages.isEmpty else { throw URLError(.networkConnectionLost) }
        return messages.removeFirst()
    }
    func close() async {}
}

@Test func aDisconnectedSpeakerStreamKeepsItsRecognizedTextAndRejectsFurtherAudio() async throws {
    let socket = SpeakerSocketFixture(messages: [
        #"{"code":0,"voice_id":"stream-1"}"#,
        #"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"已识别的内容。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":0,"end_time":1000}}"#
    ])
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "stream-1")
    try await connection.start()
    _ = try await connection.receive()
    await #expect(throws: URLError.self) { _ = try await connection.receive() }
    await #expect(throws: OnlineSpeakerConnection.ConnectionError.invalidState) { try await connection.send(samples: [0.1]) }
    #expect(await connection.sentences.first?.text == "已识别的内容。")
    #expect(await !connection.isFinished)
}

@Test func onlineSpeakerConnectionReportsCompletionOnlyAfterTheProviderFinalMessage() async throws {
    let socket = SpeakerSocketFixture(messages: [
        #"{"code":0,"voice_id":"stream-1"}"#,
        #"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"最后一句。","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":1000}}"#,
        #"{"code":0,"voice_id":"stream-1","final":1}"#
    ])
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "stream-1")
    try await connection.start()
    try await connection.finishSending()
    _ = try await connection.receive()
    #expect(await !connection.isFinished)
    let speech = try await connection.receive()
    #expect(await connection.isFinished)
    #expect(speech.first?.text == "最后一句。")
    await #expect(throws: OnlineSpeakerConnection.ConnectionError.invalidState) { _ = try await connection.receive() }
}

@Test func earlyProviderCompletionReportsAnInterruptionAndKeepsRecognizedSpeech() async throws {
    let socket = SpeakerSocketFixture(messages: [
        #"{"code":0,"voice_id":"stream-1"}"#,
        #"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"已识别。","sentence_type":1,"sentence_id":0,"speaker_id":0,"start_time":0,"end_time":1000}}"#,
        #"{"code":0,"voice_id":"stream-1","final":1}"#
    ])
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "stream-1")
    try await connection.start()
    _ = try await connection.receive()
    await #expect(throws: OnlineSpeakerConnection.ConnectionError.endedBeforeAudioFinished) { _ = try await connection.receive() }
    #expect(await !connection.isFinished)
    #expect(await connection.sentences.first?.text == "已识别。")
}

@Test func aRejectedSpeakerHandshakeNeverSendsAudio() async throws {
    let socket = SpeakerSocketFixture(messages: [#"{"code":4002,"message":"authentication failed","voice_id":"stream-1"}"#])
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "stream-1")
    await #expect(throws: OnlineSpeakerStream.StreamError.service(4002)) { try await connection.start() }
    await #expect(throws: OnlineSpeakerConnection.ConnectionError.invalidState) { try await connection.send(samples: [0.1]) }
    #expect(await socket.sent.isEmpty)
}

@Test func aFinalMessageCannotBeMistakenForASuccessfulHandshake() async throws {
    let socket = SpeakerSocketFixture(messages: [#"{"code":0,"voice_id":"stream-1","final":1}"#])
    let connection = OnlineSpeakerConnection(socket: socket, voiceID: "stream-1")
    await #expect(throws: OnlineSpeakerConnection.ConnectionError.endedBeforeAudioFinished) { try await connection.start() }
    await #expect(throws: OnlineSpeakerConnection.ConnectionError.invalidState) { try await connection.send(samples: [0.1]) }
    #expect(await socket.sent.isEmpty)
}

@Test func tencentSpeakerStreamSignsItsWebSocketRequest() throws {
    let url = try TencentSpeakerStreamRequest.url(appID: "123456", secretID: "test-id", secretKey: "test-secret", voiceID: "stream-test", timestamp: 1_700_000_000, nonce: 12_345)
    #expect(url.scheme == "wss")
    #expect(url.host == "asr.cloud.tencent.com")
    #expect(url.path == "/asr/v2/123456")
    let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(query.first(where: { $0.name == "signature" })?.value == "WvopHVmbJuhb0ZngInNhgLl0qj8=")
    #expect(query.first(where: { $0.name == "voice_id" })?.value == "stream-test")
    #expect(query.first(where: { $0.name == "engine_model_type" })?.value == "16k_zh_en_speaker_2.0")
    #expect(url.absoluteString.contains("%3D"))
}

@Test func tencentSpeakerStreamRejectsUnsafeCredentialsAndStreamIdentifiers() {
    #expect(throws: TencentSpeakerStreamRequest.RequestError.invalidConfiguration) {
        try TencentSpeakerStreamRequest.url(appID: "123/456", secretID: "test-id", secretKey: "secret", voiceID: "stream-test", timestamp: 1_700_000_000, nonce: 123)
    }
    #expect(throws: TencentSpeakerStreamRequest.RequestError.invalidConfiguration) {
        try TencentSpeakerStreamRequest.url(appID: "123456", secretID: "test-id&other=1", secretKey: "secret", voiceID: "stream-test", timestamp: 1_700_000_000, nonce: 123)
    }
}

@Test func onlineSpeakerStreamRejectsOtherStreamsWithoutLosingKnownSpeech() throws {
    var stream = OnlineSpeakerStream()
    try stream.receive(Data(#"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"确认预算。","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":1000}}"#.utf8))
    #expect(throws: OnlineSpeakerStream.StreamError.wrongStream) {
        try stream.receive(Data(#"{"code":0,"voice_id":"stream-2","sentences":{"sentence":"另一场会议","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":1000}}"#.utf8))
    }
    #expect(stream.sentences.first?.text == "确认预算。")
}

@Test func onlineSpeakerStreamRevisesASentenceAndKeepsUnknownSpeakersUnidentified() throws {
    var stream = OnlineSpeakerStream()
    try stream.receive(Data(#"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"先讨论","sentence_type":0,"sentence_id":0,"speaker_id":-1,"start_time":1000,"end_time":2000}}"#.utf8))
    #expect(stream.sentences.count == 1)
    #expect(stream.sentences[0].speakerID == nil)
    #expect(!stream.sentences[0].isFinal)
    try stream.receive(Data(#"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"先讨论预算。","sentence_type":1,"sentence_id":0,"speaker_id":2,"start_time":1000,"end_time":2500}}"#.utf8))
    #expect(stream.sentences.count == 1)
    #expect(stream.sentences[0].text == "先讨论预算。")
    #expect(stream.sentences[0].speakerID == 2)
    #expect(stream.sentences[0].start == 1)
    #expect(stream.sentences[0].end == 2.5)
    #expect(stream.sentences[0].isFinal)
}

@Test func onlineSpeakerStreamDoesNotReplaceFinalSpeechWithALateDraft() throws {
    var stream = OnlineSpeakerStream()
    try stream.receive(Data(#"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"确认预算。","sentence_type":1,"sentence_id":0,"speaker_id":1,"start_time":0,"end_time":1000}}"#.utf8))
    try stream.receive(Data(#"{"code":0,"voice_id":"stream-1","sentences":{"sentence":"确认","sentence_type":0,"sentence_id":0,"speaker_id":-1,"start_time":0,"end_time":500}}"#.utf8))
    #expect(stream.sentences.first?.text == "确认预算。")
    #expect(stream.sentences.first?.isFinal == true)
}
