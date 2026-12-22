import Foundation
import Testing
import MeetingScribeCore

@Test func qwenRunTaskMatchesBailianStreamingSchemaAndHotwords() throws {
    let vocabulary = QwenASRRunTask.vocabulary(from: [
        "夏总", "祺元项目", "夏总", " ", "一个超过十五个字符的超长专有名词测试",
    ])
    #expect(vocabulary == ["夏总": 4, "祺元项目": 4])
    let task = QwenASRRunTask(
        taskID: "task-1",
        vocabulary: vocabulary,
        context: [
            QwenASRContextMessage(role: "user", text: "我们在讨论夏总的项目。"),
            QwenASRContextMessage(role: "assistant", text: "好的，继续讨论夏总的项目。"),
        ],
        maxSentenceSilence: 800
    )
    let data = try task.messageData()
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let header = try #require(json["header"] as? [String: Any])
    #expect(header["action"] as? String == "run-task")
    #expect(header["task_id"] as? String == "task-1")
    #expect(header["streaming"] as? String == "duplex")
    let payload = try #require(json["payload"] as? [String: Any])
    #expect(payload["task_group"] as? String == "audio")
    #expect(payload["task"] as? String == "asr")
    #expect(payload["function"] as? String == "recognition")
    #expect(payload["model"] as? String == "qwen-audio-3.1-asr-flash-streaming")
    let parameters = try #require(payload["parameters"] as? [String: Any])
    #expect(parameters["format"] as? String == "pcm")
    #expect(parameters["sample_rate"] as? Int == 16_000)
    #expect(parameters["vad_model"] as? String == "far_field_meeting_16k")
    #expect(parameters["heartbeat"] as? Bool == true)
    #expect(parameters["max_sentence_silence"] as? Int == 800)
    #expect(parameters["vocabulary"] as? [String: Int] == ["夏总": 4, "祺元项目": 4])
    let input = try #require(payload["input"] as? [String: Any])
    let context = try #require(input["context"] as? [[String: Any]])
    #expect(context.count == 2)
    #expect(context[0]["role"] as? String == "user")
    let userContent = try #require(context[0]["content"] as? [[String: Any]])
    #expect(userContent.first?["type"] as? String == "input_text")
    #expect(userContent.first?["text"] as? String == "我们在讨论夏总的项目。")
    #expect(context[1]["role"] as? String == "assistant")
    let assistantContent = try #require(context[1]["content"] as? [[String: Any]])
    #expect(assistantContent.first?["type"] as? String == "text")

    let finish = try JSONSerialization.jsonObject(with: task.finishTaskData()) as? [String: Any]
    let finishHeader = try #require(finish?["header"] as? [String: Any])
    #expect(finishHeader["action"] as? String == "finish-task")
    #expect(finishHeader["task_id"] as? String == "task-1")
}

@Test func qwenRunTaskWithoutContextSendsAnEmptyInputObject() throws {
    let data = try QwenASRRunTask(taskID: "task-empty").messageData()
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let payload = try #require(json["payload"] as? [String: Any])
    let input = try #require(payload["input"] as? [String: Any])
    #expect(input.isEmpty)
    let parameters = try #require(payload["parameters"] as? [String: Any])
    #expect(parameters["vocabulary"] == nil)
    #expect(parameters["max_sentence_silence"] == nil)
}

@Test func qwenEndpointSupportsQwenPlatformURLsBailianWorkspaceIDsAndRejectsOtherHosts() throws {
    let defaultURL = try QwenASRRunTask.endpoint(workspaceID: "")
    #expect(defaultURL.absoluteString == "wss://cn-beijing.maas.qianwenaiapi.com/api-ws/v1/inference")
    #expect(try QwenASRRunTask.endpoint(workspaceID: "   ").absoluteString == defaultURL.absoluteString)

    let platformBase = try QwenASRRunTask.endpoint(workspaceID: "https://cn-beijing.maas.qianwenaiapi.com/compatible-mode/v1")
    #expect(platformBase.absoluteString == "wss://cn-beijing.maas.qianwenaiapi.com/api-ws/v1/inference")
    let platformHost = try QwenASRRunTask.endpoint(workspaceID: "cn-beijing.maas.qianwenaiapi.com")
    #expect(platformHost.absoluteString == "wss://cn-beijing.maas.qianwenaiapi.com/api-ws/v1/inference")

    let workspaceHost = try QwenASRRunTask.endpoint(workspaceID: "ws-abc123")
    #expect(workspaceHost.absoluteString == "wss://ws-abc123.cn-beijing.maas.aliyuncs.com/api-ws/v1/inference")

    #expect(throws: QwenASRConfigurationError.invalidWorkspaceID) {
        try QwenASRRunTask.endpoint(workspaceID: "ws-abc/path")
    }
    #expect(throws: QwenASRConfigurationError.invalidWorkspaceID) {
        try QwenASRRunTask.endpoint(workspaceID: "https://evil.example.com/api-ws/v1/inference")
    }
    #expect(throws: QwenASRConfigurationError.invalidWorkspaceID) {
        try QwenASRRunTask.endpoint(workspaceID: "wss://cn-beijing.maas.qianwenaiapi.com.evil.com/x")
    }
}

@Test func qwenStreamPublishesFinalSentencesWithMillisecondTimesAndIgnoresHeartbeats() throws {
    var stream = QwenASRStream()
    try stream.receive(Data(#"{"header":{"task_id":"t","task_uuid":"u","event":"task-started","attributes":{}},"payload":{}}"#.utf8))
    #expect(stream.isStarted)
    #expect(stream.changedSentences.isEmpty)

    try stream.receive(Data(#"{"header":{"task_id":"t","event":"result-generated","attributes":{}},"payload":{"output":{"sentence":{"sentence_id":0,"begin_time":0,"end_time":null,"text":"","channel_id":0,"speaker_id":null,"sentence_end":false,"heartbeat":true,"words":[]}}}}"#.utf8))
    #expect(stream.changedSentences.isEmpty)
    #expect(stream.sentences.isEmpty)

    try stream.receive(Data(#"{"header":{"task_id":"t","event":"result-generated","attributes":{}},"payload":{"output":{"sentence":{"sentence_id":1,"begin_time":160,"end_time":null,"text":"请把祺元","channel_id":0,"sentence_end":false,"words":[]}}}}"#.utf8))
    #expect(stream.changedSentences.isEmpty)

    let final = #"{"header":{"task_id":"t","event":"result-generated","attributes":{}},"payload":{"output":{"sentence":{"sentence_id":1,"begin_time":160,"end_time":6360,"text":"请把祺元项目的报告发给洛柯。","channel_id":0,"speaker_id":2,"sentence_end":true,"words":[]}},"usage":{"duration":6}}}"#
    try stream.receive(Data(final.utf8))
    let sentence = try #require(stream.changedSentences.first)
    #expect(sentence.id == 1)
    #expect(sentence.text == "请把祺元项目的报告发给洛柯。")
    #expect(sentence.start == 0.16 && sentence.end == 6.36)
    #expect(sentence.isFinal)
    #expect(sentence.speakerID == 2)

    try stream.receive(Data(final.utf8))
    #expect(stream.changedSentences.isEmpty)

    try stream.receive(Data(#"{"header":{"task_id":"t","event":"task-finished","attributes":{}},"payload":{"output":{},"usage":{"duration":6}}}"#.utf8))
    #expect(stream.isFinished)
    #expect(stream.changedSentences.isEmpty)
    #expect(stream.sentences.count == 1)
}

@Test func qwenStreamReportsTaskFailuresWithProviderDetail() throws {
    var stream = QwenASRStream()
    try stream.receive(Data(#"{"header":{"task_id":"t","task_uuid":"u","event":"task-started","attributes":{}},"payload":{}}"#.utf8))
    #expect(throws: QwenASRStream.StreamError.taskFailed("InvalidApiKey: Invalid API-key provided.")) {
        try stream.receive(Data(#"{"header":{"task_id":"t","event":"task-failed","error_code":"InvalidApiKey","error_message":"Invalid API-key provided."},"payload":{}}"#.utf8))
    }
}

@Test func qwenConnectionSendsPcm16AudioAfterTaskStartedAndFinishesOnTaskFinished() async throws {
    let task = QwenASRRunTask(taskID: "task-1", vocabulary: ["夏总": 4])
    let socket = QwenSocketFixture(messages: [
        #"{"header":{"task_id":"task-1","task_uuid":"u","event":"task-started","attributes":{}},"payload":{}}"#,
        #"{"header":{"task_id":"task-1","event":"result-generated","attributes":{}},"payload":{"output":{"sentence":{"sentence_id":1,"begin_time":0,"end_time":1200,"text":"夏总同意就行。","sentence_end":true,"speaker_id":0,"words":[]}}}}"#,
        #"{"header":{"task_id":"task-1","event":"task-finished","attributes":{}},"payload":{"output":{},"usage":{"duration":1}}}"#,
    ])
    let connection = QwenASRConnection(socket: socket, runTask: try task.messageData(), finishTask: try task.finishTaskData())
    try await connection.start()
    try await connection.send(samples: [0, 0.5, -1])
    let changes = try await connection.receiveChanges()
    #expect(changes.map(\.text) == ["夏总同意就行。"])
    #expect(await !connection.isStreamFinished())
    try await connection.finishSending()
    let end = try await connection.receiveChanges()
    #expect(end.isEmpty)
    #expect(await connection.isStreamFinished())

    let sent = await socket.sent
    #expect(sent.count == 3)
    guard case .text(let runTask) = sent[0] else { Issue.record("expected run-task text"); return }
    #expect(runTask.contains("\"action\":\"run-task\"") || runTask.contains("\"action\" : \"run-task\""))
    #expect(sent[1] == .binary(Data([0, 0, 0, 64, 0, 128])))
    guard case .text(let finishTask) = sent[2] else { Issue.record("expected finish-task text"); return }
    #expect(finishTask.contains("\"action\":\"finish-task\"") || finishTask.contains("\"action\" : \"finish-task\""))
    await #expect(throws: QwenASRConnection.ConnectionError.invalidState) { try await connection.send(samples: [0.1]) }
}

@Test func qwenConnectionRejectsAudioBeforeTaskStartedAndStopsAfterTaskFailed() async throws {
    let task = QwenASRRunTask(taskID: "task-2")
    let failing = QwenSocketFixture(messages: [
        #"{"header":{"task_id":"task-2","event":"task-failed","error_code":"InvalidParameter","error_message":"UNSUPPORTED_FORMAT"},"payload":{}}"#,
    ])
    let failed = QwenASRConnection(socket: failing, runTask: try task.messageData(), finishTask: try task.finishTaskData())
    await #expect(throws: QwenASRStream.StreamError.taskFailed("InvalidParameter: UNSUPPORTED_FORMAT")) {
        try await failed.start()
    }
    await #expect(throws: QwenASRConnection.ConnectionError.invalidState) { try await failed.send(samples: [0.1]) }
    #expect(await failing.sent.count == 1)
}

@Test func qwenFactoryRequiresApiKeyAndValidEndpointAddressBeforeConnecting() async {
    await #expect(throws: QwenASRConfigurationError.missingCredentials) {
        let factory = QwenASRConnectionFactory(credentialsProvider: { nil })
        try await factory.prepare()
    }
    await #expect(throws: QwenASRConfigurationError.missingCredentials) {
        let factory = QwenASRConnectionFactory(credentialsProvider: {
            QwenASRCredentials(apiKey: "  ", workspaceID: "")
        })
        try await factory.prepare()
    }
    await #expect(throws: QwenASRConfigurationError.invalidWorkspaceID) {
        let factory = QwenASRConnectionFactory(credentialsProvider: {
            QwenASRCredentials(apiKey: "sk-test", workspaceID: "ws bad/id")
        })
        try await factory.prepare()
    }
    await #expect(throws: QwenASRConfigurationError.invalidWorkspaceID) {
        let factory = QwenASRConnectionFactory(credentialsProvider: {
            QwenASRCredentials(apiKey: "sk-test", workspaceID: "https://evil.example.com")
        })
        try await factory.prepare()
    }
    let keyOnly = QwenASRConnectionFactory(credentialsProvider: {
        QwenASRCredentials(apiKey: "sk-test", workspaceID: "")
    })
    try? await keyOnly.prepare()
    let platformURL = QwenASRConnectionFactory(credentialsProvider: {
        QwenASRCredentials(apiKey: "sk-test", workspaceID: "https://cn-beijing.maas.qianwenaiapi.com/compatible-mode/v1")
    })
    try? await platformURL.prepare()
}

private actor QwenSocketFixture: OnlineSpeakerSocket {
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
