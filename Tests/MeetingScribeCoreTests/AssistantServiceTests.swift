import Foundation
import Testing
import MeetingScribeCore

@Test func omittedStaleAdviceDoesNotInflateTheRequestOrRemainAnEditableSchemaTarget() async throws {
    var meeting = MeetingRecord(title: "旧卡片不进入当前模型范围", mode: .online)
    let speech = Utterance(text: "当前只核对新的交付安排。", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let cards: [[String: Any]] = (0..<1_500).map { index in
        ["id": UUID().uuidString, "kind": "reminder", "question": "旧提醒\(index)", "text": "已过时的背景。", "status": "stale", "utteranceIDs": [speech.id.uuidString]]
    }
    let legacy = try JSONSerialization.data(withJSONObject: ["revision": 8, "assistance": cards])
    let initial = try JSONDecoder().decode(AssistantState.self, from: legacy)
    let content = String(decoding: try JSONEncoder().encode(AssistantOutput()), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model, initialState: initial, initialMeeting: meeting)
    await assistant.observe(meeting)
    let request = try #require(await transport.request?.httpBody)
    #expect(request.count <= 40_000)
    let body = try JSONSerialization.jsonObject(with: request) as! [String: Any]
    let format = body["format"] as! [String: Any]
    let properties = format["properties"] as! [String: Any]
    let assistance = properties["assistance"] as! [String: Any]
    let items = assistance["items"] as! [String: Any]
    let fields = items["properties"] as! [String: Any]
    let allowedID = fields["id"] as! [String: Any]
    #expect(allowedID["type"] as? String == "null")
    #expect(await assistant.snapshot().assistance.count == 1_500)
}

@Test func assistantResponseSchemaCapsGeneratedTextWithoutChangingReferenceBoundaries() async throws {
    var meeting = MeetingRecord(title: "结构化文本长度", mode: .online)
    meeting.utterances = [Utterance(text: "按照条款，周五能验收吗？", start: 0, end: 1, source: .system, speaker: .remote)]
    let content = String(decoding: try JSONEncoder().encode(AssistantOutput()), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let request = try #require(await transport.request?.httpBody)
    let body = try JSONSerialization.jsonObject(with: request) as! [String: Any]
    let format = body["format"] as! [String: Any]
    let properties = format["properties"] as! [String: Any]
    let assistance = properties["assistance"] as! [String: Any]
    let assistanceText = (((assistance["items"] as! [String: Any])["properties"] as! [String: Any])["text"] as! [String: Any])
    #expect(assistanceText["maxLength"] as? Int == 900)
    let answer = properties["answer"] as! [String: Any]
    let answerText = (answer["properties"] as! [String: Any])["text"] as! [String: Any]
    #expect(answerText["maxLength"] as? Int == 1_200)
}

@Test func aFocusedQuestionKeepsRelevantConfirmedNotesWithinBudgetAndDisclosesTheReducedContext() async throws {
    var meeting = MeetingRecord(title: "长会纪要中的定向提问", mode: .online)
    for index in 0..<40 {
        let text = index == 0 ? "BLUE_SENTINEL_471 的交付期限是周二上午。" : "第\(index)项议题包含了若干已经讨论的细节。"
        meeting.utterances.append(Utterance(text: text, start: Double(index * 30), end: Double(index * 30 + 20), source: .system, speaker: .remote))
    }
    let seed = MeetingAssistant(model: ManyPriorNotesModel())
    await seed.observe(meeting)
    let noteID = try #require(await seed.snapshot().notes.first?.id)
    try await seed.confirmNote(noteID)
    let prior = await seed.snapshot()
    let answer = AssistantOutput(answer: AnswerProposal(text: "BLUE_SENTINEL_471 的交付期限是周二上午。", utteranceIDs: [meeting.utterances[0].id], status: .ready))
    let content = String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model, initialState: prior, initialMeeting: meeting)
    await assistant.ask("BLUE_SENTINEL_471 目前的交付安排是什么？", in: meeting, selectedUtteranceID: meeting.utterances[0].id)
    let request = try #require(await transport.request?.httpBody)
    let body = try JSONSerialization.jsonObject(with: request) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    #expect(messages.reduce(0) { $0 + $1["content"]!.utf8.count } <= 14_000)
    #expect(request.count <= 40_000)
    let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
    let notes = input["existingNotes"] as! [[String: Any]]
    #expect(notes.contains { $0["id"] as? String == noteID.uuidString && $0["isConfirmed"] as? Bool == true })
    let state = await assistant.snapshot()
    #expect(state.notes.count == prior.notes.count)
    #expect(state.notes.first?.isConfirmed == true)
    #expect(state.conversation.last?.status == .ready)
    let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
    let conversation = saved["conversation"] as! [[String: Any]]
    #expect((conversation.last?["contextNote"] as? String)?.contains("部分") == true)
}

private struct ManyPriorNotesModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        var notes: [NoteProposal] = []
        for (index, speech) in context.meeting.utterances.enumerated() {
            for detail in 0..<8 {
                let relevant = index == 0 && detail == 0
                let text = relevant ? "BLUE_SENTINEL_471 的交付期限是周二上午。" : "历史议题\(index)-\(detail)：" + String(repeating: "保留已经讨论的相关细节。", count: 10)
                notes.append(NoteProposal(kind: relevant ? .action : .topic, text: text, utteranceIDs: [speech.id]))
            }
        }
        return AssistantOutput(notes: notes)
    }
}

@Test func reducedAutonomousContextRemainsVisibleAfterTheMeetingIsReopened() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "自主整理的参考范围", mode: .online)
    for index in 0..<20 {
        meeting.utterances.append(Utterance(text: "第\(index)项议题包含若干已经讨论的细节。", start: Double(index * 30), end: Double(index * 30 + 20), source: .system, speaker: .remote))
    }
    try await archive.save(meeting)
    let seed = MeetingAssistant(model: ManyPriorNotesModel())
    await seed.observe(meeting)
    let prior = await seed.snapshot()
    let content = String(decoding: try JSONEncoder().encode(AssistantOutput()), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: FixtureAssistantHTTP(data: data))
    let assistant = MeetingAssistant(model: model, initialState: prior, initialMeeting: meeting)
    await assistant.observe(meeting, forceRefresh: true)
    try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
    let restored = try await MeetingArchive(directory: root).loadAssistant(for: meeting.id)
    #expect(restored.notes.count == prior.notes.count)
    #expect(restored.issue == nil)
    let visible = try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as! [String: Any]
    #expect((visible["contextNote"] as? String)?.contains("部分") == true)
}

@Test func aLongMeetingIsProcessedInBoundedRequestsWithoutDroppingItsEarlierFacts() async throws {
    var meeting = MeetingRecord(title: "长会议完整整理", mode: .online)
    for index in 0..<100 {
        meeting.utterances.append(Utterance(text: "FACT-\(index) " + String(repeating: "这是该事项的讨论细节。", count: 30),
            start: Double(index * 30), end: Double(index * 30 + 28), source: .system, speaker: .remote))
    }
    let transport = BoundedMeetingHTTP()
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(Set(state.notes.map(\.text)) == Set((0..<100).map { "FACT-\($0)" }))
    #expect(await transport.seenSpeech == Set(meeting.utterances.map(\.id)))
    // The complete message content budget includes instructions and JSON; full HTTP
    // bodies also include constrained-decoding schema, so they have a separate cap.
    #expect(await transport.messageSizes.allSatisfy { $0 <= 14_000 })
    #expect(await transport.requestSizes.allSatisfy { $0 <= 40_000 })
    #expect(state.issue == nil)
}

private actor BoundedMeetingHTTP: AssistantHTTPTransport {
    var failAfter: Int?
    init(failAfter: Int? = nil) { self.failAfter = failAfter }
    func resume() { failAfter = nil }
    var seenSpeech = Set<UUID>()
    var receipts: [UUID: Int] = [:]
    var messageSizes: [Int] = []
    var requestSizes: [Int] = []
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data = request.httpBody!
        requestSizes.append(data.count)
        if let failAfter, requestSizes.count > failAfter { throw URLError(.timedOut) }
        let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let messages = body["messages"] as! [[String: String]]
        messageSizes.append(messages.reduce(0) { $0 + $1["content"]!.utf8.count })
        let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
        let speech = input["speech"] as! [[String: Any]]
        let notes = speech.map { item -> NoteProposal in
            let id = UUID(uuidString: item["id"] as! String)!
            seenSpeech.insert(id)
            receipts[id, default: 0] += 1
            return NoteProposal(kind: .topic, text: String((item["text"] as! String).split(separator: " ").first!), utteranceIDs: [id])
        }
        let content = String(decoding: try JSONEncoder().encode(AssistantOutput(notes: notes)), as: UTF8.self)
        let response = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
        return (response, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Test func aNewSpeechAfterRestartDoesNotResubmitTheWholeAlreadyProcessedMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "长会继续增量整理", mode: .online)
    for index in 0..<60 {
        meeting.utterances.append(Utterance(text: "FACT-\(index) " + String(repeating: "这是该事项的讨论细节。", count: 30),
            start: Double(index * 30), end: Double(index * 30 + 28), source: .system, speaker: .remote))
    }
    let transport = BoundedMeetingHTTP()
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let first = MeetingAssistant(model: model)
    await first.observe(meeting)
    try await archive.save(meeting)
    try await archive.saveAssistant(await first.snapshot(), for: meeting.id)
    let completedRequests = await transport.requestSizes.count
    let reopened = MeetingAssistant(model: model, initialState: try await MeetingArchive(directory: root).loadAssistant(for: meeting.id), initialMeeting: meeting)
    let next = Utterance(text: "FACT-60 新增一项需要保留的讨论。", start: 1_800, end: 1_820, source: .system, speaker: .remote)
    meeting.utterances.append(next)
    await reopened.observe(meeting)
    #expect(await transport.requestSizes.count <= completedRequests + 2)
    #expect(await reopened.snapshot().notes.count == 61)
    #expect(await reopened.snapshot().notes.contains { $0.text == "FACT-60" && $0.utteranceIDs == [next.id] })
}

@Test func aPartialLongMeetingResultSurvivesALaterRequestFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "分批整理中断", mode: .online)
    for index in 0..<24 {
        meeting.utterances.append(Utterance(text: "FACT-\(index) " + String(repeating: "这是该事项的讨论细节。", count: 30),
            start: Double(index * 30), end: Double(index * 30 + 28), source: .system, speaker: .remote))
    }
    let transport = BoundedMeetingHTTP(failAfter: 1)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.first?.text == "FACT-0")
    #expect(!state.notes.isEmpty && state.notes.count < 24)
    #expect(state.issue?.contains("部分发言尚未完成整理") == true)
    try await archive.save(meeting)
    try await archive.saveAssistant(state, for: meeting.id)
    await transport.resume()
    let restored = MeetingAssistant(model: model, initialState: try await MeetingArchive(directory: root).loadAssistant(for: meeting.id), initialMeeting: meeting)
    await restored.observe(meeting)
    #expect(await restored.snapshot().notes.count == 24)
    #expect(await restored.snapshot().issue == nil)
    #expect(await transport.receipts.count == 24)
    #expect(await transport.receipts.values.allSatisfy { $0 == 1 })
}

@Test func oldPinnedEvidenceIsNotResentInsideCachedAdviceButRemainsAvailableForReview() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "长会中的已忽略建议", mode: .online)
    let original = Utterance(text: "HISTORICAL_SPEECH_ONLY_9362：" + String(repeating: "背景说明和已讨论的细节。", count: 500), start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [original]
    let output = AssistantOutput(assistance: [AssistanceProposal(kind: .reminder, question: "核对客户确认", text: "仍需取得客户确认。", status: .ready, utteranceIDs: [original.id])])
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: payload)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let cardID = try #require(await assistant.snapshot().assistance.first?.id)
    await assistant.dismissAssistance(cardID)
    for index in 0..<90 {
        meeting.utterances.append(Utterance(text: "例行进展说明第\(index)条。", start: Double(index + 3), end: Double(index + 4), source: .system, speaker: .remote))
    }
    await assistant.observe(meeting)
    let request = try #require(await transport.request?.httpBody)
    let resendsOldPin = String(decoding: request, as: UTF8.self).contains("HISTORICAL_SPEECH_ONLY_9362")
    #expect(!resendsOldPin)
    let body = try JSONSerialization.jsonObject(with: request) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
    let cards = try #require(input["existingAssistance"] as? [[String: Any]])
    #expect(cards.first?["id"] as? String == cardID.uuidString)
    #expect(cards.first?["isDismissed"] as? Bool == true)
    try await archive.save(meeting)
    try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
    #expect(try await MeetingArchive(directory: root).loadAssistant(for: meeting.id).assistance.first?.sourceTexts?[original.id] == original.text)
}

@Test func aNewMeetingQuestionGetsAFocusedEvidenceCheckBeforeItsAnswerIsShownReady() async throws {
    var meeting = MeetingRecord(title: "新问题单独核对", mode: .online)
    let speech = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let transport = UncheckedQuestionHTTP(speechID: speech.id)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.assistance.count == 1)
    #expect(state.assistance.first?.status == .insufficientEvidence)
    #expect(state.assistance.first?.text == "测试通过与客户书面确认均尚未核实。")
    #expect(state.conversation.isEmpty)
    #expect(await transport.calls == 2)
}

private actor UncheckedQuestionHTTP: AssistantHTTPTransport {
    let speechID: UUID
    var calls = 0
    init(speechID: UUID) { self.speechID = speechID }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let messages = body["messages"] as! [[String: String]]
        let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
        let manual = input["question"] as? [String: Any] != nil
        let output = manual
            ? AssistantOutput(answer: AnswerProposal(text: "测试通过与客户书面确认均尚未核实。", utteranceIDs: [speechID], status: .insufficientEvidence))
            : AssistantOutput(assistance: [AssistanceProposal(kind: .question, question: "按照验收条款，十二月四日能验收吗？", text: "取决于测试结果和客户确认。", status: .ready, utteranceIDs: [speechID])])
        let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
        let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Test func aQuotedDeadlineKeepsTheOriginalWordsAndItsSupportingSpeechWhenSaved() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "期限按原文提取", mode: .online)
    let speech = Utterance(text: "我负责报告，下周三上午提交验收报告。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    try await archive.save(meeting)
    let raw: [String: Any] = ["notes": [["id": NSNull(), "kind": "action", "text": "提交验收报告", "utteranceIDs": [speech.id.uuidString],
        "ownerUtteranceID": speech.id.uuidString, "due": ["quote": "下周三上午", "utteranceID": speech.id.uuidString]]], "assistance": [], "answer": NSNull()]
    let content = String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: FixtureAssistantHTTP(data: payload))
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    let note = try #require(state.notes.first)
    #expect(note.due == "下周三上午")
    #expect(note.ownerUtteranceID == speech.id)
    #expect(note.sourceTexts?[speech.id] == speech.text)
    try await archive.saveAssistant(state, for: meeting.id)
    #expect(try await MeetingArchive(directory: root).loadAssistant(for: meeting.id).notes.first?.due == "下周三上午")
}

@Test func aModelOmittingCommitmentFieldsGetsGroundedOwnerAndDeadline() async throws {
    var meeting = MeetingRecord(title: "模型漏填待办字段", mode: .online)
    let speech = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    let question = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 3, end: 6, source: .system, speaker: .remote)
    meeting.utterances = [speech, question]
    let raw: [String: Any] = ["notes": [["kind": "action", "text": "提交测试结果", "utteranceIDs": [speech.id.uuidString, question.id.uuidString],
        "ownerUtteranceID": NSNull(), "due": "十二月四日能验收吗？"]], "assistance": []]
    let content = String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: FixtureAssistantHTTP(data: payload))
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let note = try #require(await assistant.snapshot().notes.first)
    #expect(note.ownerUtteranceID == speech.id)
    #expect(note.due == "十二月三日")
}

@Test func aDeadlineQuoteCannotClaimAnUnrelatedSpeechAsItsSource() async throws {
    var meeting = MeetingRecord(title: "期限引用必须对应原话", mode: .online)
    let owner = Utterance(text: "我周四提交报告。", start: 0, end: 2, source: .microphone, speaker: .you)
    let unrelated = Utterance(text: "我来安排下周议程。", start: 2, end: 4, source: .system, speaker: .remote)
    meeting.utterances = [owner, unrelated]
    let raw: [String: Any] = ["notes": [["kind": "action", "text": "提交报告", "utteranceIDs": [owner.id.uuidString],
        "ownerUtteranceID": owner.id.uuidString, "due": ["quote": "周四", "utteranceID": unrelated.id.uuidString]]], "assistance": []]
    let content = String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: FixtureAssistantHTTP(data: payload))
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let note = try #require(await assistant.snapshot().notes.first)
    #expect(note.text == "提交报告")
    #expect(note.due == nil)
    #expect(note.utteranceIDs == [owner.id])
}

@Test func anExplicitCommitmentMissedByGeneralAssistanceGetsOneFocusedMinutesPass() async throws {
    var meeting = MeetingRecord(title: "明确承诺不能被其他问题挤掉", mode: .online)
    let speech = Utterance(text: "我负责报告，下周三上午交付报告。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let transport = MissedCommitmentHTTP(speechID: speech.id)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let note = try #require(await assistant.snapshot().notes.first)
    #expect(note.kind == .action && note.text == "交付报告")
    #expect(note.ownerUtteranceID == speech.id)
    #expect(note.due == "下周三上午")
    #expect(await transport.calls == 2)
}

private actor MissedCommitmentHTTP: AssistantHTTPTransport {
    let speechID: UUID
    let initiallyIncomplete: Bool
    let initialText: String?
    let bareFocusedNotes: Bool
    var calls = 0
    init(speechID: UUID, initiallyIncomplete: Bool = false, initialText: String? = nil, bareFocusedNotes: Bool = false) {
        self.speechID = speechID; self.initiallyIncomplete = initiallyIncomplete; self.initialText = initialText; self.bareFocusedNotes = bareFocusedNotes
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let messages = body["messages"] as! [[String: String]]
        let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
        let preferences = input["preferences"] as! [String: Any]
        let focused = preferences["questionsEnabled"] as? Bool == false && preferences["remindersEnabled"] as? Bool == false
        let notes: [[String: Any]] = focused ? [["kind": "action", "text": "交付报告", "utteranceIDs": [speechID.uuidString], "ownerUtteranceID": speechID.uuidString,
            "due": ["quote": "下周三上午", "utteranceID": speechID.uuidString]]] : initiallyIncomplete
            ? [["kind": "action", "text": initialText ?? "我负责报告，下周三上午交付报告。", "utteranceIDs": [speechID.uuidString], "ownerUtteranceID": speechID.uuidString]] : []
        let raw: [String: Any] = ["notes": notes, "assistance": []]
        let content = String(decoding: try JSONSerialization.data(withJSONObject: focused && bareFocusedNotes ? notes as Any : raw as Any), as: UTF8.self)
        let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Test func aFocusedMinutesPassAcceptsACloudModelsBareNotesArray() async throws {
    var meeting = MeetingRecord(title: "补查返回纪要数组", mode: .online)
    let speech = Utterance(text: "我负责报告，下周三上午交付报告。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let transport = MissedCommitmentHTTP(speechID: speech.id, bareFocusedNotes: true)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.first?.due == "下周三上午")
    #expect(state.notes.first?.ownerUtteranceID == speech.id)
    #expect(state.issue == nil)
}

@Test func anIncompleteCommitmentIsSupplementedWithoutAddingADuplicateTask() async throws {
    var meeting = MeetingRecord(title: "待办字段漏提取", mode: .online)
    let speech = Utterance(text: "我负责报告，下周三上午交付报告。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let transport = MissedCommitmentHTTP(speechID: speech.id, initiallyIncomplete: true)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.count == 1)
    #expect(state.notes.first?.due == "下周三上午")
    #expect(state.notes.first?.ownerUtteranceID == speech.id)
    #expect(await transport.calls == 2)
}

@Test func aDeadlineSupplementIsKeptEvenWhenTheTaskWordingDoesNotChange() async throws {
    var meeting = MeetingRecord(title: "相同文案补全期限", mode: .online)
    let speech = Utterance(text: "我负责报告，下周三上午交付报告。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let transport = MissedCommitmentHTTP(speechID: speech.id, initiallyIncomplete: true, initialText: "交付报告")
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.count == 1)
    #expect(state.notes.first?.text == "交付报告")
    #expect(state.notes.first?.due == "下周三上午")
}

@Test func aFailedMinutesSupplementKeepsTheAlreadyPreparedNotesAndReportsTheGap() async throws {
    var meeting = MeetingRecord(title: "补查失败不丢已有纪要", mode: .online)
    let speech = Utterance(text: "我负责报告，下周三上午交付报告。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let transport = FailedMinutesSupplementHTTP(speechID: speech.id)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.first?.text == "讨论报告交付安排")
    #expect(state.issue?.contains("补查") == true)
    #expect(await transport.calls == 2)
}

private actor FailedMinutesSupplementHTTP: AssistantHTTPTransport {
    let speechID: UUID
    var calls = 0
    init(speechID: UUID) { self.speechID = speechID }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        if calls > 1 { throw URLError(.timedOut) }
        let output = AssistantOutput(notes: [NoteProposal(kind: .topic, text: "讨论报告交付安排", utteranceIDs: [speechID])])
        let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
        let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Test func longEditingHistoryStaysInTheArchiveWithoutInflatingTheNextModelRequest() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "长会中的人工修订", mode: .online)
    let speech = Utterance(text: "我周五交付报告", start: 0, end: 2, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    try await archive.save(meeting)
    let output = AssistantOutput(notes: [NoteProposal(kind: .action, text: "交付报告", utteranceIDs: [speech.id])],
        answer: AnswerProposal(text: "当前待办依据这段发言，人工修订应保留。", utteranceIDs: [speech.id], status: .ready))
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: payload)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let noteID = try #require(await assistant.snapshot().notes.first?.id)
    for revision in 0..<80 {
        try await assistant.editNote(noteID, text: "HISTORY_ONLY_\(revision)：" + String(repeating: "过去的编辑内容。", count: 100))
    }
    try await assistant.editNote(noteID, text: "当前待办：交付报告，附风险说明。")
    try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
    await assistant.ask("现在的待办是什么？", in: meeting, selectedUtteranceID: speech.id)
    let request = try #require(await transport.request?.httpBody)
    #expect(request.count < 30_000)
    let body = String(decoding: request, as: UTF8.self)
    let containsOldEditingHistory = body.contains("HISTORY_ONLY_")
    #expect(!containsOldEditingHistory)
    #expect(body.contains("当前待办：交付报告，附风险说明。"))
    #expect(body.contains(speech.text))
    #expect(await assistant.snapshot().conversation.last?.status == .ready)
    let restored = try await MeetingArchive(directory: root).loadAssistant(for: meeting.id)
    #expect(restored.notes.first?.revisions.count == 81)
    #expect(restored.notes.first?.revisions.contains(where: { $0.contains("HISTORY_ONLY_79") }) == true)
}

@Test func aManualAnswerIsUsableWhenUnrequestedAutonomousFieldsHaveInvalidShapes() async throws {
    let explanation = "现有资料未提供金额，请补充报价。"
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": "{\"notes\":[],\"assistance\":[{\"text\":\"多余的自动建议\"}],\"answer\":{\"text\":\"\(explanation)\",\"status\":\"insufficientEvidence\",\"utteranceIDs\":[],\"passageIDs\":[]}}"]])
    let transport = FixtureAssistantHTTP(data: payload)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.ask("金额是多少？", in: MeetingRecord(title: "手动问题", mode: .online))
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text == explanation)
    #expect(await assistant.snapshot().assistance.isEmpty)
}

@Test func askingAboutAReplacedSpeechClipKeepsItsOriginalWordsAndMarksTheAnswerForReview() async throws {
    var meeting = MeetingRecord(title: "从旧引用继续提问", mode: .online)
    let earlier = Utterance(text: "提议周五上线", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utteranceHistory = [earlier]
    meeting.utterances = [Utterance(text: "提议周五验收，上线时间待客户确认", start: 0, end: 4, source: .system, speaker: .remote)]
    let output = AssistantOutput(answer: AnswerProposal(text: "旧发言中是提议周五上线，需结合修订后的原话复核。", utteranceIDs: [earlier.id], status: .ready))
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: payload)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model, initialMeeting: meeting)
    await assistant.ask("这段当时说了什么？", in: meeting, selectedUtteranceID: earlier.id)
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .stale)
    #expect(answer.utteranceIDs == [earlier.id])
    #expect(answer.sourceTexts?[earlier.id] == earlier.text)
    let requestData = try #require(await transport.request?.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: requestData) as? [String: Any])
    let messages = try #require(body["messages"] as? [[String: String]])
    let inputData = try #require(messages.last?["content"]?.data(using: .utf8))
    let input = try #require(try JSONSerialization.jsonObject(with: inputData) as? [String: Any])
    let question = try #require(input["question"] as? [String: Any])
    let selected = try #require(question["selectedUtterance"] as? [String: Any])
    #expect(selected["text"] as? String == earlier.text)
    #expect(question["selectionRequiresReview"] as? Bool == true)
}

@Test func aRealAssistantAdapterDecodesStructuredOllamaOutputAndKeepsEvidence() async throws {
    var meeting = MeetingRecord(title: "模型接入", mode: .online)
    let speech = Utterance(text: "确认周一上线", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let output = AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周一上线", utteranceIDs: [speech.id])])
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: payload)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture-model"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.first?.text == "周一上线")
    #expect(await assistant.snapshot().notes.first?.utteranceIDs == [speech.id])
    let request = try #require(await transport.request)
    #expect(request.httpMethod == "POST")
    let requestData = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: requestData) as? [String: Any])
    #expect(body["model"] as? String == "fixture-model")
    #expect(body["stream"] as? Bool == false)
    let format = try #require(body["format"] as? [String: Any])
    #expect(format["type"] as? String == "object")
    let options = try #require(body["options"] as? [String: Any])
    #expect(options["temperature"] as? Double == 0.2)
    let messages = try #require(body["messages"] as? [[String: String]])
    #expect(messages.last?["content"]?.contains(speech.id.uuidString) == true)
}

@Test func disablingThinkingIsSentOnlyWhenTheConfigurationRequestsIt() async throws {
    let output = AssistantOutput(answer: AnswerProposal(text: "资料不足", utteranceIDs: [], status: .insufficientEvidence))
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
    let endpoint = URL(string: "https://example.invalid/v1/chat/completions")!
    var meeting = MeetingRecord(title: "云端请求", mode: .online)
    meeting.utterances = [Utterance(text: "确认周一上线", start: 0, end: 1, source: .system, speaker: .remote)]

    let disabledTransport = FixtureAssistantHTTP(data: payload)
    let disabled = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(endpoint, apiKey: "test-only-key"), model: "Qwen/Qwen3.6-35B-A3B", disablesThinking: true), transport: disabledTransport)
    await MeetingAssistant(model: disabled).observe(meeting)
    let disabledData = try #require(await disabledTransport.request?.httpBody)
    let disabledBody = try #require(try JSONSerialization.jsonObject(with: disabledData) as? [String: Any])
    #expect(disabledBody["enable_thinking"] as? Bool == false)

    let defaultTransport = FixtureAssistantHTTP(data: payload)
    let standard = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(endpoint, apiKey: "test-only-key"), model: "Qwen/Qwen2.5-7B-Instruct"), transport: defaultTransport)
    await MeetingAssistant(model: standard).observe(meeting)
    let defaultData = try #require(await defaultTransport.request?.httpBody)
    let defaultBody = try #require(try JSONSerialization.jsonObject(with: defaultData) as? [String: Any])
    #expect(defaultBody["enable_thinking"] == nil)
}

private actor FixtureAssistantHTTP: AssistantHTTPTransport {
    let data: Data
    var request: URLRequest?
    init(data: Data) { self.data = data }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        self.request = request
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Test func theSelectedCloudModelUsesItsEndpointAndBearerKey() async throws {
    let output = AssistantOutput(answer: AnswerProposal(text: "资料不足", utteranceIDs: [], status: .insufficientEvidence))
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let payload = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
    let transport = FixtureAssistantHTTP(data: payload)
    let endpoint = URL(string: "https://example.invalid/v1/chat/completions")!
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(endpoint, apiKey: "test-only-key"), model: "chosen-cloud-model"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.ask("交付日期？", in: MeetingRecord(title: "云端请求", mode: .online))
    #expect(await assistant.snapshot().conversation.last?.status == .insufficientEvidence)
    let request = try #require(await transport.request)
    #expect(request.url == endpoint)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only-key")
    let data = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["model"] as? String == "chosen-cloud-model")
}

@Test func assistantConnectionCheckUsesOnlySyntheticContextAndRequiresAnAnswer() async throws {
    let response = AssistantOutput(answer: AnswerProposal(text: "测试会议定于周五。", utteranceIDs: [], status: .insufficientEvidence))
    let model = ConnectionCheckModel(output: response)
    try await AssistantConnectionCheck.run(using: model)
    let context = try #require(await model.context)
    #expect(context.meeting.title == "连接测试")
    #expect(context.meeting.utterances.isEmpty)
    #expect(context.knowledge.isEmpty)
    #expect(context.question != nil)
}

@Test func assistantConnectionCheckRejectsMissingAnswers() async throws {
    let model = ConnectionCheckModel(output: AssistantOutput())
    await #expect(throws: AssistantServiceError.self) { try await AssistantConnectionCheck.run(using: model) }
}

@Test func assistantConnectionCheckExercisesTheCloudQuestionProtocol() async throws {
    let output = AssistantOutput(answer: AnswerProposal(text: "没有会议记录，无法确认。", utteranceIDs: [], status: .insufficientEvidence))
    let answer = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": answer]]]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/chat")!, apiKey: "synthetic-key"), model: "test-model"), transport: transport)
    try await AssistantConnectionCheck.run(using: model)
    let request = try #require(await transport.request)
    let body = try #require(request.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["model"] as? String == "test-model")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-key")
    #expect(String(decoding: body, as: UTF8.self).contains("连接测试"))
}

private actor ConnectionCheckModel: AssistantGenerating {
    let output: AssistantOutput
    var context: AssistantContext?
    init(output: AssistantOutput) { self.output = output }
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        self.context = context
        return output
    }
}

@Test func anUnavailableOnlineAssistantGivesARecoverableMessage() async {
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "fixture"), model: "fixture"), transport: UnavailableAssistantHTTP())
    let assistant = MeetingAssistant(model: model)
    await assistant.ask("会议有哪些待办？", in: MeetingRecord(title: "连接失败", mode: .online))
    let answer = await assistant.snapshot().conversation.last
    #expect(answer?.status == .failed)
    #expect(answer?.text.contains("辅助服务") == true)
    #expect(answer?.text.contains("继续") == true)
}

private struct UnavailableAssistantHTTP: AssistantHTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.cannotConnectToHost) }
}

@Test func aSlowOnlineAnswerTimesOutAndPreservesTheMeeting() async throws {
    var meeting = MeetingRecord(title: "超时仍保留原话", mode: .online)
    meeting.utterances = [Utterance(text: "交付时间需要确认。", start: 0, end: 2, source: .system, speaker: .remote)]
    let model = ChatAssistantModel(
        configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "fixture"), model: "fixture", requestTimeout: 0.05),
        transport: SlowAssistantHTTP()
    )
    let assistant = MeetingAssistant(model: model)
    await assistant.ask("交付时间是什么？", in: meeting)
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .failed)
    #expect(answer.text.contains("超时"))
    #expect(meeting.utterances.first?.text == "交付时间需要确认。")
}

private struct SlowAssistantHTTP: AssistantHTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .seconds(2))
        throw URLError(.cannotConnectToHost)
    }
}

@Test func anUnresponsiveTransportCannotExtendTheAssistantDeadline() async throws {
    let model = ChatAssistantModel(
        configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "fixture"), model: "fixture", requestTimeout: 0.05),
        transport: CancellationIgnoringAssistantHTTP()
    )
    let assistant = MeetingAssistant(model: model)
    let start = ContinuousClock.now
    await assistant.ask("有什么待办？", in: MeetingRecord(title: "请求超时", mode: .online))
    let elapsed = start.duration(to: .now)
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .failed)
    #expect(answer.text.contains("超时"))
    #expect(elapsed < .seconds(1))
}

private struct CancellationIgnoringAssistantHTTP: AssistantHTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { continuation.resume() }
        }
        throw URLError(.cannotConnectToHost)
    }
}

@Test func aQuestionAlreadyCancelledDoesNotSendMeetingData() async throws {
    let transport = CountingCancelledAssistantHTTP()
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "fixture"), model: "fixture"), transport: transport)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await AssistantConnectionCheck.run(using: model)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    try await Task.sleep(for: .milliseconds(50))
    #expect(await transport.calls == 0)
}

private actor CountingCancelledAssistantHTTP: AssistantHTTPTransport {
    private(set) var calls = 0
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        throw URLError(.cannotConnectToHost)
    }
}

@Test func cancellingAnUnresponsiveAssistantReturnsWithoutWaitingForTransport() async throws {
    let model = ChatAssistantModel(
        configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "fixture"), model: "fixture", requestTimeout: 5),
        transport: CancellationIgnoringAssistantHTTP()
    )
    let assistant = MeetingAssistant(model: model)
    let task = Task { await assistant.ask("有什么待办？", in: MeetingRecord(title: "取消请求", mode: .online)) }
    try await Task.sleep(for: .milliseconds(50))
    let start = ContinuousClock.now
    task.cancel()
    await assistant.cancelQuestion()
    await task.value
    #expect(start.duration(to: .now) < .seconds(1))
    #expect(await assistant.snapshot().conversation.last?.status == .cancelled)
}

@Test func cancellingASlowOnlineAnswerKeepsItCancelled() async throws {
    let model = ChatAssistantModel(
        configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "fixture"), model: "fixture", requestTimeout: 1),
        transport: SlowAssistantHTTP()
    )
    let assistant = MeetingAssistant(model: model)
    let meeting = MeetingRecord(title: "取消提问", mode: .online)
    let task = Task { await assistant.ask("有什么待办？", in: meeting) }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await assistant.cancelQuestion()
    await task.value
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .cancelled)
}

@Test func removingReferenceScopeDoesNotResendAnOldCitedDocumentThroughCachedAdvice() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("条款.txt")
    try "条款安排：OUT_OF_SCOPE_SENTINEL_8293".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let passage = try #require(document.passages.first)
    var meeting = MeetingRecord(title: "参考范围切换", mode: .online)
    let speech = Utterance(text: "请核对条款安排", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let output = AssistantOutput(assistance: [AssistanceProposal(kind: .reminder, question: "条款安排", text: "OUT_OF_SCOPE_SENTINEL_8293", status: .ready, utteranceIDs: [speech.id], passageIDs: [passage.id])])
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://example.invalid/v1/chat/completions")!, apiKey: "test-only-key"), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().assistance.first?.knowledge.first?.id == passage.id)
    await assistant.setKnowledgeScope(KnowledgeScope())
    await assistant.ask("当前会议重点是什么？", in: meeting)
    let request = try #require(await transport.request)
    let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
    #expect(!body.contains("OUT_OF_SCOPE_SENTINEL_8293"))
    #expect(body.contains(speech.text))
    #expect(await assistant.snapshot().assistance.first?.knowledge.first?.id == passage.id)
}

@Test func meetingBackgroundAndGoalsAreSentAsAssistantContextAndGuidedByInstructions() async throws {
    var meeting = MeetingRecord(title: "预算沟通", mode: .online,
                                background: "客户去年预算为八十万元，本次希望不增加总额。",
                                goals: "确认最终报价区间与审批负责人。")
    meeting.utterances = [Utterance(text: "我们报价八十五万元，下周确认。", start: 0, end: 2, source: .system, speaker: .remote)]
    let output = AssistantOutput(answer: AnswerProposal(text: "尚未确认，需要核对。", utteranceIDs: [meeting.utterances[0].id], status: .insufficientEvidence))
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.ask("报价是否有变化？", in: meeting)
    let request = try #require(await transport.request?.httpBody)
    let body = try JSONSerialization.jsonObject(with: request) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    #expect(messages.first?["content"]?.contains("background 或 goals") == true)
    #expect(messages.first?["content"]?.contains("跟进目标") == true)
    let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
    #expect(input["background"] as? String == "客户去年预算为八十万元，本次希望不增加总额。")
    #expect(input["goals"] as? String == "确认最终报价区间与审批负责人。")
}

@Test func veryLongBackgroundIsClippedSoTheAssistantStillFitsItsContextBudget() async throws {
    var meeting = MeetingRecord(title: "长背景", mode: .online,
                                background: String(repeating: "很长的背景资料内容。", count: 1_200),
                                goals: String(repeating: "很长的目标说明。", count: 400))
    meeting.utterances = [Utterance(text: "现在确认时间。", start: 0, end: 1, source: .system, speaker: .remote)]
    let output = AssistantOutput(answer: AnswerProposal(text: "尚未确认。", utteranceIDs: [], status: .insufficientEvidence))
    let content = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
    let data = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": content]])
    let transport = FixtureAssistantHTTP(data: data)
    let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: .ollama(URL(string: "http://localhost:11434/api/chat")!), model: "fixture"), transport: transport)
    let assistant = MeetingAssistant(model: model)
    await assistant.ask("几点确认？", in: meeting)
    let state = await assistant.snapshot()
    #expect(state.conversation.last?.status != .failed)
    #expect(state.conversation.last?.text.contains("尚未确认") == true)
    let request = try #require(await transport.request?.httpBody)
    let body = try JSONSerialization.jsonObject(with: request) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    #expect(messages.reduce(0) { $0 + $1["content"]!.utf8.count } <= 14_000)
    let input = try JSONSerialization.jsonObject(with: Data(messages.last!["content"]!.utf8)) as! [String: Any]
    let background = try #require(input["background"] as? String)
    let goals = try #require(input["goals"] as? String)
    #expect(background.utf8.count <= 1_800 && background.hasSuffix("…"))
    #expect(goals.utf8.count <= 900 && goals.hasSuffix("…"))
}
