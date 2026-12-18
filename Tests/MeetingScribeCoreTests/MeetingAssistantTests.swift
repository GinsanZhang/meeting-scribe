import Foundation
import Testing
import MeetingScribeCore

@Test func aShortExplicitQuestionStillGetsAnAutomaticCandidateWithoutManualInput() async throws {
    for text in ["为什么？", "Why?"] {
        var meeting = MeetingRecord(title: "短问题不能漏掉", mode: .online)
        let speech = Utterance(text: text, start: 0, end: 1, source: .system, speaker: .remote)
        meeting.utterances = [speech]
        let assistant = MeetingAssistant(model: ClarifyingShortQuestionModel())
        await assistant.observe(meeting)
        let card = try #require(await assistant.snapshot().assistance.first)
        #expect(card.kind == .question && card.question == text)
        #expect(card.status == .insufficientEvidence)
        #expect(card.text == "请补充指的是哪一项安排，当前问题缺少具体背景。")
        #expect(card.utteranceIDs == [speech.id])
        #expect(await assistant.snapshot().conversation.isEmpty)
    }
}

private struct ClarifyingShortQuestionModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        guard let question = context.question else { return AssistantOutput() }
        return AssistantOutput(answer: AnswerProposal(text: "请补充指的是哪一项安排，当前问题缺少具体背景。",
            utteranceIDs: question.selectedUtteranceID.map { [$0] } ?? [], status: .insufficientEvidence))
    }
}

@Test func dismissedAdviceCannotReturnWithNewWordingUntilItsSupportingContextChanges() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "忽略后降低打扰", mode: .online)
    let speech = Utterance(text: "测试预计周五提交，客户确认仍在等待。", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    try await archive.save(meeting)
    let first = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [AssistanceProposal(kind: .reminder,
        question: "需要核对客户确认", text: "确认目前尚未取得。", status: .ready, utteranceIDs: [speech.id])])))
    await first.observe(meeting)
    let id = try #require(await first.snapshot().assistance.first?.id)
    await first.dismissAssistance(id)
    try await archive.saveAssistant(await first.snapshot(), for: meeting.id)
    let restored = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [AssistanceProposal(kind: .reminder,
        question: "请关注客户反馈", text: "建议确认客户是否已经认可。", status: .ready, utteranceIDs: [speech.id])])),
        initialState: try await MeetingArchive(directory: root).loadAssistant(for: meeting.id), initialMeeting: meeting)
    await restored.observe(meeting)
    let unchanged = await restored.snapshot()
    #expect(unchanged.assistance.count == 1)
    #expect(unchanged.assistance.first?.id == id && unchanged.assistance.first?.isDismissed == true)
    meeting.utterances[0].text = "测试改为下周一提交，客户提出了新的验收条件。"
    await restored.observe(meeting)
    #expect(await restored.snapshot().assistance.filter { !$0.isDismissed }.count == 1)
}

@Test func aQuestionAloneDoesNotBecomeACommittedTaskOrDecision() async throws {
    var meeting = MeetingRecord(title: "提问不是承诺", mode: .online)
    let question = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let output = AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "十二月四日验收", utteranceIDs: [question.id], ownerUtteranceID: question.id, due: "十二月四日"),
        NoteProposal(kind: .decision, text: "十二月四日验收", utteranceIDs: [question.id]),
        NoteProposal(kind: .openQuestion, text: "核实验收时间", utteranceIDs: [question.id])
    ], assistance: [AssistanceProposal(kind: .question, question: question.text, text: "尚需核实验收条件。", status: .insufficientEvidence, utteranceIDs: [question.id])])
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: output))
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.count == 1)
    #expect(state.notes.first?.kind == .openQuestion)
    #expect(state.assistance.first?.status == .insufficientEvidence)
    #expect(state.issue != nil)
}

@Test(.timeLimit(.minutes(1))) func anExplicitMeetingQuestionIsVisibleAsPreparingBeforeItsCandidateAnswerArrives() async throws {
    var meeting = MeetingRecord(title: "主动问题处理状态", mode: .online)
    let question = Utterance(text: "按验收条款，周五能发布吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let model = PreparingQuestionModel(questionID: question.id)
    let assistant = MeetingAssistant(model: model)
    let observing = Task { await assistant.observe(meeting) }
    await model.waitUntilStarted()
    let pending = try #require(await assistant.snapshot().assistance.first)
    #expect(pending.kind == .question)
    #expect(pending.status == .preparing)
    #expect(pending.utteranceIDs == [question.id])
    #expect(pending.sourceTexts?[question.id] == question.text)
    await model.release()
    await observing.value
    let completed = await assistant.snapshot()
    #expect(completed.assistance.count == 1)
    #expect(completed.assistance.first?.id == pending.id)
    #expect(completed.assistance.first?.status == .insufficientEvidence)
    #expect(completed.assistance.first?.text == "缺少验收完成和客户确认信息，请先核实这两个条件。")
    #expect(completed.conversation.isEmpty)
}

private actor PreparingQuestionModel: AssistantGenerating {
    let questionID: UUID
    var started = false
    var released = false
    var startWaiters: [CheckedContinuation<Void, Never>] = []
    var releaseWaiter: CheckedContinuation<Void, Never>?
    init(questionID: UUID) { self.questionID = questionID }
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        started = true
        startWaiters.forEach { $0.resume() }; startWaiters.removeAll()
        if !released { await withCheckedContinuation { releaseWaiter = $0 } }
        return AssistantOutput(assistance: [AssistanceProposal(kind: .question, question: "周五能否发布？",
            text: "缺少验收完成和客户确认信息，请先核实这两个条件。", status: .insufficientEvidence, utteranceIDs: [questionID])])
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func release() { released = true; releaseWaiter?.resume(); releaseWaiter = nil }
}

@Test func aMeetingQuestionAutomaticallyGetsAFocusedAnswerWhenTheGeneralSummaryMissesIt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条件.txt")
    try "验收条件：必须测试通过并取得客户书面确认。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("knowledge"))
    let document = try await library.importFile(file)
    var meeting = MeetingRecord(title: "不用手动提问", mode: .online)
    let question = Utterance(text: "按验收条件，周五能发布吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let model = MissedQuestionModel()
    let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    let answer = try #require(state.assistance.first { $0.kind == .question })
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text == "尚需确认测试通过及客户书面确认，当前不能确定周五是否能发布。")
    #expect(answer.utteranceIDs == [question.id])
    #expect(answer.knowledge.map(\.documentID) == [document.id])
    #expect(state.conversation.isEmpty)
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().assistance.filter { $0.kind == .question }.count == 1)
    #expect(await model.focusedQuestions == [question.text])
}

private actor MissedQuestionModel: AssistantGenerating {
    var focusedQuestions: [String] = []
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        guard let question = context.question else { return AssistantOutput() }
        focusedQuestions.append(question.text)
        return AssistantOutput(answer: AnswerProposal(text: "尚需确认测试通过及客户书面确认，当前不能确定周五是否能发布。",
            utteranceIDs: question.selectedUtteranceID.map { [$0] } ?? [], status: .insufficientEvidence, passageIDs: context.knowledge.map(\.id)))
    }
}

@Test func merelyRepeatingAMeetingQuestionIsNotShownAsAReadyCandidateAnswer() async throws {
    var meeting = MeetingRecord(title: "问题不是答案", mode: .online)
    let question = Utterance(text: "测试没有完成，周五能发布吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(model: EchoedQuestionModel())
    await assistant.observe(meeting)
    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .insufficientEvidence)
    #expect(card.text == "测试尚未完成，是否发布需先核实验收条件。")
    #expect(card.utteranceIDs == [question.id])
}

private struct EchoedQuestionModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        let speech = context.meeting.utterances[0]
        if context.question != nil {
            return AssistantOutput(answer: AnswerProposal(text: "测试尚未完成，是否发布需先核实验收条件。", utteranceIDs: [speech.id], status: .insufficientEvidence))
        }
        return AssistantOutput(assistance: [AssistanceProposal(kind: .question, question: "周五能发布吗？", text: "周五能发布吗？", status: .ready, utteranceIDs: [speech.id])])
    }
}

@Test(.timeLimit(.minutes(1))) func liveAssistantObserversReceiveThePreparingQuestionBeforeInferenceCompletes() async throws {
    var meeting = MeetingRecord(title: "秘书实时事件", mode: .online)
    let question = Utterance(text: "周五是否能验收并发布？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let model = PreparingQuestionModel(questionID: question.id)
    defer { Task { await model.release() } }
    let assistant = MeetingAssistant(model: model)
    var iterator = await assistant.updates().makeAsyncIterator()
    let initial = try #require(await iterator.next())
    #expect(initial.assistance.isEmpty)
    let processing = Task { await assistant.observe(meeting) }
    await model.waitUntilStarted()
    let preparing = try #require(await iterator.next())
    #expect(preparing.assistance.first?.status == .preparing)
    await model.release()
    await processing.value
    var finished: AssistantState?
    while let update = await iterator.next() {
        if update.assistance.first?.status == .insufficientEvidence { finished = update; break }
    }
    #expect(finished?.assistance.first?.text == "缺少验收完成和客户确认信息，请先核实这两个条件。")
    #expect(finished?.revision ?? 0 > preparing.revision)
}

@Test(.timeLimit(.minutes(1))) func reopeningAnInterruptedAutonomousQuestionShowsRetryInsteadOfEndlessPreparation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "退出后恢复准备中的问题", mode: .online)
    let question = Utterance(text: "周五能否完成验收并发布？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    try await archive.save(meeting)
    let model = PreparingQuestionModel(questionID: question.id)
    defer { Task { await model.release() } }
    let assistant = MeetingAssistant(model: model)
    let snapshot = meeting
    let processing = Task { await assistant.observe(snapshot) }
    await model.waitUntilStarted()
    let pending = await assistant.snapshot()
    try await archive.saveAssistant(pending, for: meeting.id)
    await model.release()
    await processing.value
    let saved = try await MeetingArchive(directory: root).loadAssistant(for: meeting.id)
    let restored = MeetingAssistant(model: UnavailableAssistantModel(), initialState: saved, initialMeeting: meeting)
    let reopened = await restored.snapshot()
    #expect(reopened.assistance.first?.status == .failed)
    #expect(reopened.assistance.first?.text.contains("重新准备") == true)
    #expect(reopened.assistance.first?.utteranceIDs == [question.id])
    #expect(reopened.revision > pending.revision)
}

@Test func retryingAFailedMeetingQuestionUpdatesThatCardWithoutStartingAManualConversationOrRepeatingTheSummary() async throws {
    var meeting = MeetingRecord(title: "单条自动问题重试", mode: .online)
    let question = Utterance(text: "按测试条件，周五能发布吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let model = RecoveringQuestionModel()
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let failed = try #require(await assistant.snapshot().assistance.first)
    #expect(failed.status == .failed)
    await model.restoreConnection()
    await assistant.retryAssistance(failed.id, in: meeting)
    let recovered = await assistant.snapshot()
    #expect(recovered.assistance.count == 1)
    #expect(recovered.assistance.first?.id == failed.id)
    #expect(recovered.assistance.first?.status == .insufficientEvidence)
    #expect(recovered.assistance.first?.text == "尚缺测试通过和客户确认的信息，请核实后再决定。")
    #expect(recovered.conversation.isEmpty)
    #expect(await model.summaryRequests == 1)
}

private actor RecoveringQuestionModel: AssistantGenerating {
    var available = false
    var summaryRequests = 0
    func restoreConnection() { available = true }
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        if context.question == nil { summaryRequests += 1 }
        guard available else { throw URLError(.cannotConnectToHost) }
        return AssistantOutput(answer: AnswerProposal(text: "尚缺测试通过和客户确认的信息，请核实后再决定。",
            utteranceIDs: context.meeting.utterances.map(\.id), status: .insufficientEvidence))
    }
}

@Test func clearSpokenQuestionsDoNotDependOnTheRecognizerChoosingAQuestionMark() async throws {
    var meeting = MeetingRecord(title: "转录标点不阻断问题识别", mode: .online)
    let chinese = Utterance(text: "按照验收条件，周五能发布吗。", start: 0, end: 3, source: .system, speaker: .remote)
    let english = Utterance(text: "Can we release on Friday.", start: 3, end: 6, source: .system, speaker: .remote)
    let statement = Utterance(text: "目前计划周五发布，仍需客户确认。", start: 6, end: 9, source: .microphone, speaker: .you)
    meeting.utterances = [chinese, english, statement]
    let model = MissedQuestionModel()
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let questions = await assistant.snapshot().assistance.filter { $0.kind == .question }
    #expect(questions.count == 2)
    #expect(Set(questions.flatMap(\.utteranceIDs)) == Set([chinese.id, english.id]))
    #expect(await model.focusedQuestions == [chinese.text, english.text])
}

@Test(.timeLimit(.minutes(1))) func reopeningAnInterruptedManualAnswerOffersRetryWithoutPretendingTheOldRequestIsRunning() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var draft = MeetingRecord(title: "中断问答恢复", mode: .online)
    let speech = Utterance(text: "周五验收，周一上线", start: 0, end: 2, source: .system, speaker: .remote)
    draft.utterances = [speech]
    let meeting = draft
    try await archive.save(meeting)
    let model = PreparingQuestionModel(questionID: speech.id)
    defer { Task { await model.release() } }
    let assistant = MeetingAssistant(model: model)
    let asking = Task { await assistant.ask("交付日期是什么？", in: meeting) }
    await model.waitUntilStarted()
    let pending = await assistant.snapshot()
    try await archive.saveAssistant(pending, for: meeting.id)
    await model.release()
    await asking.value
    let saved = try await MeetingArchive(directory: root).loadAssistant(for: meeting.id)
    let restored = MeetingAssistant(model: UnavailableAssistantModel(), initialState: saved, initialMeeting: meeting)
    let answer = try #require(await restored.snapshot().conversation.first)
    #expect(answer.question == "交付日期是什么？")
    #expect(answer.status == .failed)
    #expect(answer.text.contains("重新提问"))
    #expect(await restored.snapshot().revision > pending.revision)
}

@Test func stableSpeechAutomaticallyProducesStructuredMinutes() async throws {
    var meeting = MeetingRecord(title: "发布讨论", mode: .online)
    let speech = Utterance(text: "决定周一上线，周五先验收。", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .decision, text: "周五验收，周一上线", utteranceIDs: [speech.id])
    ])))

    await assistant.observe(meeting)

    let state = await assistant.snapshot()
    #expect(state.notes.map(\.text) == ["周五验收，周一上线"])
    #expect(state.notes.first?.kind == .decision)
    #expect(state.notes.first?.utteranceIDs == [speech.id])
    #expect(state.updatedAt != nil)
    #expect(state.issue == nil)
}

private struct FixedAssistantModel: AssistantGenerating {
    let output: AssistantOutput
    func generate(_ context: AssistantContext) async throws -> AssistantOutput { output }
}

@Test func anUnsupportedQuestionPreservesTheSpecificMissingInformationWithoutInventingCitations() async throws {
    let explanation = "现有会议没有收费金额或计费标准，请补充报价单后再核对。"
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: explanation, utteranceIDs: [], status: .insufficientEvidence))))
    await assistant.ask("额外收费金额是多少？", in: MeetingRecord(title: "尚无资料", mode: .online))
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text == explanation)
    #expect(answer.utteranceIDs.isEmpty && answer.knowledge.isEmpty)
}

@Test func anAnswerThatAddressesADifferentAmountQuestionCannotBeShownAsReady() async throws {
    var meeting = MeetingRecord(title: "问题相关性护栏", mode: .online)
    let speech = Utterance(text: "十二月四日可以验收。", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "十二月四日可以验收。", utteranceIDs: [speech.id], status: .ready))))

    await assistant.ask("验收费用是多少？", in: meeting)

    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text.contains("费用") || answer.text.contains("金额"))
    #expect(answer.utteranceIDs == [speech.id])
}

@Test func anInsufficientAmountAnswerStillExplainsTheMissingAmountWhenModelTextIsOffTopic() async throws {
    var meeting = MeetingRecord(title: "依据不足的金额问题", mode: .online)
    let speech = Utterance(text: "十二月四日可以验收。", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "现有资料不足，无法确定。", utteranceIDs: [speech.id], status: .insufficientEvidence))))

    await assistant.ask("验收费用是多少？", in: meeting)

    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text.contains("费用") || answer.text.contains("金额"))
    #expect(answer.text != "现有资料不足，无法确定。")
}

@Test func anAutomaticAmountQuestionWithAnOffTopicAnswerIsKeptAsInsufficientEvidence() async throws {
    var meeting = MeetingRecord(title: "自动问题金额护栏", mode: .online)
    let question = Utterance(text: "验收费用是多少？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(kind: .question, question: question.text, text: "十二月四日可以验收。", status: .ready, utteranceIDs: [question.id])
    ])))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.status == .insufficientEvidence)
    #expect(card.text.contains("费用") || card.text.contains("金额"))
}

@Test func anUnresolvedGroundedAnswerCarriesKnownTimelineFactsAndIsNotShownReady() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let passage = try #require(try await library.search("按照验收条款，十二月四日能验收吗？", scope: KnowledgeScope(documentIDs: [document.id])).first)
    var meeting = MeetingRecord(title: "答案时间线护栏", mode: .online)
    let owner = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    let condition = Utterance(text: "十二月七日上线前需获得客户确认。", start: 3, end: 6, source: .system, speaker: .remote)
    let question = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 6, end: 9, source: .system, speaker: .remote)
    meeting.utterances = [owner, condition, question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "十二月四日能否验收取决于测试结果和客户书面确认。", utteranceIDs: [question.id], status: .ready,
        passageIDs: [passage.id]))), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.ask(question.text, in: meeting, selectedUtteranceID: question.id)

    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text.contains("十二月三日"))
    #expect(answer.text.contains("十二月七日"))
}

@Test func anAnswerDoesNotTurnAStatedDateIntoAnEarlierDeadline() async throws {
    var meeting = MeetingRecord(title: "日期原话", mode: .online)
    let owner = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    let question = Utterance(text: "十二月四日能验收吗？", start: 3, end: 6, source: .system, speaker: .remote)
    meeting.utterances = [owner, question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "十二月四日能否验收取决于测试结果。测试结果需在十二月三日前提交。", utteranceIDs: [owner.id, question.id], status: .insufficientEvidence))))
    await assistant.ask(question.text, in: meeting)
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(!answer.text.contains("十二月三日前"))
    #expect(answer.text.contains(owner.text))
    #expect(answer.utteranceIDs.contains(owner.id))
}

@Test func anAutomaticAnswerDoesNotTurnAStatedDateIntoAnEarlierDeadline() async throws {
    var meeting = MeetingRecord(title: "自动回答日期原话", mode: .online)
    let owner = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    let question = Utterance(text: "十二月四日能验收吗？", start: 3, end: 6, source: .system, speaker: .remote)
    meeting.utterances = [owner, question]
    let altered = "十二月四日能否验收取决于测试结果。测试结果需在十二月三日前提交。"
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(
        assistance: [AssistanceProposal(kind: .question, question: question.text, text: altered, status: .ready, utteranceIDs: [question.id])],
        answer: AnswerProposal(text: altered, utteranceIDs: [owner.id, question.id], status: .ready))))
    await assistant.observe(meeting)
    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.status == .insufficientEvidence)
    #expect(!card.text.contains("十二月三日前"))
    #expect(card.text.contains(owner.text))
    #expect(card.utteranceIDs.contains(owner.id))
}

@Test func anAutomaticQuestionCannotHideKnownTimelineFactsFromItsAnswer() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let passage = try #require(try await library.search("按照验收条款，十二月四日能验收吗？", scope: KnowledgeScope(documentIDs: [document.id])).first)
    var meeting = MeetingRecord(title: "自动问题时间线护栏", mode: .online)
    let owner = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    let condition = Utterance(text: "十二月七日上线前需获得客户确认。", start: 3, end: 6, source: .system, speaker: .remote)
    let question = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 6, end: 9, source: .system, speaker: .remote)
    meeting.utterances = [owner, condition, question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(
            kind: .question,
            question: question.text,
            text: "十二月四日能验收，前提是测试通过并取得客户书面确认。",
            status: .ready,
            utteranceIDs: [question.id],
            passageIDs: [passage.id]
        )
    ])), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .insufficientEvidence)
    #expect(card.text.contains("十二月三日"))
    #expect(card.text.contains("十二月七日"))
}

@Test func anAutomaticQuestionCannotMarkAnUnansweredQuestionResolved() async throws {
    var meeting = MeetingRecord(title: "未回答问题状态护栏", mode: .online)
    let question = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(
            kind: .question,
            question: question.text,
            text: "十二月四日可以验收，但仍需核对测试结果和客户确认。",
            status: .resolved,
            utteranceIDs: [question.id]
        )
    ])))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .insufficientEvidence)
    #expect(card.text.contains("尚未听到") || card.text.contains("待核对"))
}

@Test func reopeningAnUnansweredResolvedQuestionDowngradesItsPersistedStatus() async throws {
    var meeting = MeetingRecord(title: "重开时保护问题状态", mode: .online)
    let question = Utterance(text: "周五能发布吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let cardID = UUID()
    let cardJSON = """
    {"id":"\(cardID.uuidString)","kind":"question","question":"\(question.text)","text":"周五可以发布。","status":"resolved","utteranceIDs":["\(question.id.uuidString)"]}
    """
    let card = try JSONDecoder().decode(AssistanceCard.self, from: Data(cardJSON.utf8))
    var saved = AssistantState()
    saved.assistance = [card]

    let reopened = MeetingAssistant(model: UnavailableAssistantModel(), initialState: saved, initialMeeting: meeting)
    let restored = try #require(await reopened.snapshot().assistance.first)
    #expect(restored.status == .insufficientEvidence)
    #expect(restored.text.contains("尚未听到") || restored.text.contains("待核对"))
}

@Test func anAutomaticQuestionWithACitedLaterAnswerMayRemainResolved() async throws {
    var meeting = MeetingRecord(title: "现场回答状态", mode: .online)
    let question = Utterance(text: "周五能发布吗？", start: 0, end: 2, source: .system, speaker: .remote)
    let answer = Utterance(text: "可以，测试已经通过，周五发布。", start: 2, end: 4, source: .microphone, speaker: .you)
    meeting.utterances = [question, answer]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(
            kind: .question,
            question: question.text,
            text: "现场已回答：周五可以发布。",
            status: .resolved,
            utteranceIDs: [question.id, answer.id]
        )
    ])))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .resolved)
}

@Test func aDocumentQuestionWithoutAKnowledgeCitationCannotBeShownAsReady() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("上线条款.txt")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try "上线条件：测试通过并取得客户书面确认。".write(to: source, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(source)
    var meeting = MeetingRecord(title: "资料引用护栏", mode: .online)
    let speech = Utterance(text: "根据上线条款，周五能发布吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "需要测试通过并取得客户确认。", utteranceIDs: [speech.id], status: .ready))), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.ask("根据上线条款，周五能发布吗？", in: meeting)

    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.knowledge.isEmpty)
    #expect(answer.text.contains("来源") || answer.text.contains("依据"))
}

@Test func anInsufficientEvidenceAnswerDoesNotAssertAnUnverifiedFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let scope = KnowledgeScope(documentIDs: [document.id])
    let passage = try #require(try await library.search("按照验收条款，十二月四日能验收吗？", scope: scope).first)
    var meeting = MeetingRecord(title: "条件尚未核实", mode: .online)
    let speech = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    for text in ["十二月四日无法验收，因为测试结果需在十二月三日提交，且需客户书面确认。",
                 "十二月四日不能验收。验收的前提是测试通过且客户书面确认，目前尚未达到这些条件。"] {
        let model = FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
            text: text, utteranceIDs: [speech.id], status: .insufficientEvidence, passageIDs: [passage.id])))
        let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
        await assistant.setKnowledgeScope(scope)
        await assistant.ask(speech.text, in: meeting)
        let answer = try #require(await assistant.snapshot().conversation.last)
        #expect(answer.status == .insufficientEvidence)
        #expect(!answer.text.contains("无法验收") && !answer.text.contains("不能验收"))
        #expect(answer.text.contains("核") || answer.text.contains("确认"))
        #expect(answer.knowledge.map(\.id) == [passage.id])
    }
}

@Test func conflictingEvidenceWithoutAnExplicitPriorityCannotSelectOneVersion() async throws {
    var meeting = MeetingRecord(title: "冲突资料不得擅自选版", mode: .online)
    let first = Utterance(text: "条款 A 要求客户书面确认。", start: 0, end: 1, source: .system, speaker: .remote)
    let second = Utterance(text: "补充条款 B 说不需要书面确认。", start: 1, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [first, second]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "两份条款不一致，目前应按补充条款 B 执行。",
        utteranceIDs: [first.id, second.id], status: .insufficientEvidence))))

    await assistant.ask("两份条款不一致，现在应按哪份执行？", in: meeting)

    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text.contains("没有说明") || answer.text.contains("不能确定"))
    #expect(!answer.text.contains("应按补充条款 B 执行"))
}

@Test func conflictingKnowledgeSourcesExplicitlyMissingPriorityCannotSelectOneVersion() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let firstFile = root.appendingPathComponent("条款A.txt")
    let secondFile = root.appendingPathComponent("条款B.txt")
    try "验收条款 A：测试通过并取得客户书面确认后才可验收。未注明优先级。".write(to: firstFile, atomically: true, encoding: .utf8)
    try "补充验收条款 B：只要测试通过即可验收。未注明签署日期或优先级。".write(to: secondFile, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let first = try await library.importFile(firstFile)
    let second = try await library.importFile(secondFile)
    let firstPassage = try #require(try await library.search("两份条款现在应按哪份执行？", scope: KnowledgeScope(documentIDs: [first.id, second.id])).first { $0.documentID == first.id })
    let secondPassage = try #require(try await library.search("两份条款现在应按哪份执行？", scope: KnowledgeScope(documentIDs: [first.id, second.id])).first { $0.documentID == second.id })
    var meeting = MeetingRecord(title: "资料优先级护栏", mode: .online)
    let speech = Utterance(text: "两份条款现在应按哪份执行？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "两份条款不一致，目前应按补充验收条款 B 执行。", utteranceIDs: [speech.id], status: .ready,
        passageIDs: [firstPassage.id, secondPassage.id]))), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [first.id, second.id]))

    await assistant.ask(speech.text, in: meeting, selectedUtteranceID: speech.id)

    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(answer.text.contains("不能确定"))
    #expect(!answer.text.contains("应按补充验收条款 B 执行"))
}

@Test func comparingConflictingClausesDoesNotInventASignatureRequirement() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let firstFile = root.appendingPathComponent("验收条款.txt")
    let secondFile = root.appendingPathComponent("补充验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: firstFile, atomically: true, encoding: .utf8)
    try "补充验收条款：不需要客户书面确认，只要测试通过就可验收。此文件未注明签署日期或优先级。".write(to: secondFile, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let first = try await library.importFile(firstFile)
    let second = try await library.importFile(secondFile)
    let scope = KnowledgeScope(documentIDs: [first.id, second.id])
    let question = "两份验收条款对于客户书面确认的要求是否一致？现在应按哪份执行？"
    let passages = try await library.search(question, scope: scope)
    #expect(Set(passages.map(\.documentID)) == Set([first.id, second.id]))
    var meeting = MeetingRecord(title: "比较验收条款", mode: .online)
    let speech = Utterance(text: question, start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    for text in [
        "两份验收条款对于客户书面确认的要求不一致。一份要求测试通过并取得客户书面确认后才可验收，另一份则不需要客户书面确认，只要测试通过即可验收。目前没有明确优先级，需进一步确认适用版本。",
        "两份验收条款对于客户书面确认的要求不一致。测试通过后，一份要求取得客户书面确认才能验收，另一份则不需要客户书面确认即可验收。目前应按哪份执行尚不清楚。"
    ] {
        let model = FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
            text: text, utteranceIDs: [speech.id], status: .insufficientEvidence, passageIDs: passages.map(\.id))))
        let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
        await assistant.setKnowledgeScope(scope)
        await assistant.ask(question, in: meeting)
        let answer = try #require(await assistant.snapshot().conversation.last)
        #expect(answer.status == .insufficientEvidence)
        #expect(answer.text.contains("不一致"))
        #expect(answer.text.contains("不需要客户书面确认"))
        #expect(!answer.text.contains("缺少：签署"))
        #expect(Set(answer.knowledge.map(\.documentID)) == Set([first.id, second.id]))
    }
}

@Test func anInferredYearCannotBecomeATaskDeadlineWhenTheOriginalSpeechOnlyGivesAMonthAndDay() async throws {
    var meeting = MeetingRecord(title: "期限不得补写年份", mode: .online)
    let speech = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [NoteProposal(
        kind: .action, text: "提交测试结果", utteranceIDs: [speech.id], ownerUtteranceID: speech.id, due: "2023-12-03") ])))
    await assistant.observe(meeting)
    let note = try #require(await assistant.snapshot().notes.first)
    #expect(note.due == nil)
    #expect(note.ownerUtteranceID == speech.id)
    #expect(note.sourceTexts?[speech.id] == speech.text)
    #expect(note.text == "提交测试结果")
}

@Test func anInventedYearInTheMinuteTextIsRejectedWhileOtherGroundedMinutesRemain() async throws {
    var meeting = MeetingRecord(title: "不能在正文补写年份", mode: .online)
    let speech = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "测试负责人承诺在2023年12月3日提交测试结果。", utteranceIDs: [speech.id], ownerUtteranceID: speech.id, due: "2023-12-03"),
        NoteProposal(kind: .topic, text: "核对测试结果提交安排", utteranceIDs: [speech.id])
    ])))
    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.notes.map(\.text) == ["核对测试结果提交安排"])
    #expect(state.issue?.contains("依据") == true)
    meeting.utterances[0].text = "我负责测试，二〇二三年十二月三日提交测试结果。"
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.contains(where: { $0.kind == .action && $0.text.contains("2023年") }))
}

@Test func revisingMeetingSpeechMarksExistingAnswersAndAdviceStale() async throws {
    var meeting = MeetingRecord(title: "原话修订影响建议", mode: .online)
    let speech = Utterance(text: "周五上线", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(
        assistance: [AssistanceProposal(kind: .question, question: "何时上线？", text: "周五", status: .ready, utteranceIDs: [speech.id])],
        answer: AnswerProposal(text: "周五", utteranceIDs: [speech.id], status: .ready))))
    await assistant.observe(meeting)
    await assistant.ask("何时上线？", in: meeting)
    await assistant.setPreferences(AssistantPreferences(minutesEnabled: false, questionsEnabled: false, remindersEnabled: false))
    meeting.utterances[0].text = "周五验收，上线时间还没确定"
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().assistance.first?.status == .stale)
    #expect(await assistant.snapshot().conversation.first?.status == .stale)
}

@Test func reopeningAssistanceAgainstRevisedSpeechRequiresReviewBeforeItIsShownAsCurrent() async throws {
    var meeting = MeetingRecord(title: "重开时校对来源", mode: .online)
    let speech = Utterance(text: "周五上线", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let first = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(
        notes: [NoteProposal(kind: .decision, text: "周五上线", utteranceIDs: [speech.id])],
        assistance: [AssistanceProposal(kind: .question, question: "何时上线？", text: "周五", status: .ready, utteranceIDs: [speech.id])],
        answer: AnswerProposal(text: "周五", utteranceIDs: [speech.id], status: .ready))))
    await first.observe(meeting)
    await first.ask("何时上线？", in: meeting)
    let id = try #require(await first.snapshot().notes.first?.id)
    try await first.confirmNote(id)
    let saved = await first.snapshot()
    meeting.utterances[0].text = "周五验收，上线时间未定"
    let reopened = MeetingAssistant(model: UnavailableAssistantModel(), initialState: saved, initialMeeting: meeting)
    let restored = await reopened.snapshot()
    #expect(restored.notes.first?.text == "周五上线")
    #expect(restored.notes.first?.needsReview == true)
    #expect(restored.notes.first?.isConfirmed == false)
    #expect(restored.assistance.first?.status == .stale)
    #expect(restored.conversation.first?.status == .stale)
    #expect(restored.issue == nil)
}

@Test func anAnswerFinishingAfterItsKnowledgeWasReplacedIsMarkedStale() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let model = PausedKnowledgeModel()
    let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    let meeting = MeetingRecord(title: "更新中的资料", mode: .online)
    let pending = Task { await assistant.ask("交付安排是什么？", in: meeting) }
    await model.waitUntilStarted()
    try "交付安排：周二上线".write(to: file, atomically: true, encoding: .utf8)
    _ = try await library.importFile(file, replacing: document.id)
    await model.release()
    await pending.value
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .stale)
    #expect(answer.knowledge.first?.version == 1)
    #expect(answer.knowledge.first?.text == "交付安排：周一上线")
}

private actor PausedKnowledgeModel: AssistantGenerating {
    var waiting: CheckedContinuation<Void, Never>?
    var started = false
    var pause: CheckedContinuation<Void, Never>?
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        started = true; waiting?.resume(); waiting = nil
        await withCheckedContinuation { pause = $0 }
        return AssistantOutput(
            notes: context.meeting.utterances.first.map { [NoteProposal(kind: .openQuestion, text: "交付时间待核实", utteranceIDs: [$0.id])] } ?? [],
            answer: AnswerProposal(text: "周一上线", utteranceIDs: [], status: .ready, passageIDs: context.knowledge.map(\.id)))
    }
    func waitUntilStarted() async { if !started { await withCheckedContinuation { waiting = $0 } } }
    func release() { pause?.resume(); pause = nil }
}

@Test func autonomousOutputFromRemovedKnowledgeCannotBecomeCurrentMinutes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let model = PausedKnowledgeModel()
    let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    var meeting = MeetingRecord(title: "撤回参考", mode: .online)
    meeting.utterances = [Utterance(text: "交付安排要核实", start: 0, end: 1, source: .microphone, speaker: .you)]
    let snapshot = meeting
    let pending = Task { await assistant.observe(snapshot) }
    await model.waitUntilStarted()
    try await library.remove(document.id)
    await model.release()
    await pending.value
    #expect(await assistant.snapshot().notes.isEmpty)
    #expect(await assistant.snapshot().issue?.contains("资料") == true)
}

@Test func anInsufficientAnswerFromChangedKnowledgeIsStillMarkedForReview() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let model = PausedInsufficientKnowledgeModel()
    let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    let pending = Task { await assistant.ask("交付安排是什么？", in: MeetingRecord(title: "资料变更中的问答", mode: .online)) }
    await model.waitUntilStarted()
    try "交付安排：周二上线".write(to: file, atomically: true, encoding: .utf8)
    _ = try await library.importFile(file, replacing: document.id)
    await model.release()
    await pending.value
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .stale)
    #expect(answer.knowledge.first?.version == 1)
}

private actor PausedInsufficientKnowledgeModel: AssistantGenerating {
    var waiting: CheckedContinuation<Void, Never>?
    var started = false
    var pause: CheckedContinuation<Void, Never>?

    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        started = true
        waiting?.resume()
        waiting = nil
        await withCheckedContinuation { pause = $0 }
        return AssistantOutput(answer: AnswerProposal(
            text: "资料尚需确认，不能直接确定交付安排。",
            utteranceIDs: [UUID()], status: .insufficientEvidence,
            passageIDs: context.knowledge.map(\.id)
        ))
    }

    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { waiting = $0 } }
    }

    func release() {
        pause?.resume()
        pause = nil
    }
}

@Test func minutesWithoutSupportingSpeechAreRejected() async {
    var meeting = MeetingRecord(title: "无依据", mode: .online)
    meeting.utterances = [Utterance(text: "今天先讨论", start: 0, end: 1, source: .microphone, speaker: .you)]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .decision, text: "虚构的承诺", utteranceIDs: [UUID()]),
        NoteProposal(kind: .action, text: "无来源的任务", utteranceIDs: [])
    ])))
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.isEmpty)
    #expect(await assistant.snapshot().issue != nil)
}

@Test func anEditedMinuteKeepsItsTextUntilTheUserAcceptsAnUpdate() async throws {
    var meeting = MeetingRecord(title: "修订保护", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = SequencedAssistantModel(outputs: [
        AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五验收", utteranceIDs: [speech.id])]),
        AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周一验收", utteranceIDs: [speech.id])]),
        AssistantOutput()
    ])
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.editNote(id, text: "周五验收，等测试确认")
    meeting.utterances[0].text = "改为周一验收"
    await assistant.observe(meeting)
    let protected = try #require(await assistant.snapshot().notes.first)
    #expect(protected.id == id)
    #expect(protected.text == "周五验收，等测试确认")
    #expect(protected.proposedUpdate?.text == "周一验收")
    try await assistant.acceptNoteUpdate(id)
    #expect(await assistant.snapshot().notes.first?.text == "周一验收")
    #expect(await assistant.snapshot().notes.first?.proposedUpdate == nil)
    let prior = try #require(await assistant.snapshot().notes.first?.revisionHistory.last)
    #expect(prior.text == "周五验收，等测试确认")
    #expect(prior.utteranceIDs == [speech.id])
    #expect(prior.sourceTexts?[speech.id] == "周五验收")
    #expect(await assistant.snapshot().notes.first?.needsReview == false)
    #expect(await assistant.snapshot().notes.first?.sourceTexts?[speech.id] == "改为周一验收")
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.first?.needsReview == false)
}

private actor SequencedAssistantModel: AssistantGenerating {
    var outputs: [AssistantOutput]
    init(outputs: [AssistantOutput]) { self.outputs = outputs }
    func generate(_ context: AssistantContext) async throws -> AssistantOutput { outputs.removeFirst() }
}

@Test func aMeetingQuestionGetsAnAnswerWithoutManualInput() async throws {
    var meeting = MeetingRecord(title: "会上提问", mode: .online)
    let plan = Utterance(text: "安排是周五验收、周一上线", start: 0, end: 2, source: .microphone, speaker: .you)
    let question = Utterance(text: "周五能发布吗？", start: 3, end: 4, source: .system, speaker: .remote)
    meeting.utterances = [plan, question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(kind: .question, question: "周五能发布吗？", text: "当前安排是周五验收、周一上线，发布条件仍需确认。", status: .ready, utteranceIDs: [plan.id, question.id])
    ])))
    await assistant.observe(meeting)
    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.kind == .question)
    #expect(card.status == .ready)
    #expect(card.text.contains("周一上线"))
    #expect(card.utteranceIDs == [plan.id, question.id])
}

@Test func ignoredAdviceStaysIgnoredAndPauseStillAllowsMinutes() async throws {
    var meeting = MeetingRecord(title: "减少打扰", mode: .online)
    let speech = Utterance(text: "先验收再上线，请确认测试时间", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let output = AssistantOutput(
        notes: [NoteProposal(kind: .openQuestion, text: "测试完成时间待确认", utteranceIDs: [speech.id])],
        assistance: [AssistanceProposal(kind: .followUp, question: "测试何时完成？", text: "建议确认测试时间", status: .ready, utteranceIDs: [speech.id])]
    )
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: output))
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().assistance.first?.id)
    await assistant.dismissAssistance(id)
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().assistance.count == 1)
    #expect(await assistant.snapshot().assistance.first?.isDismissed == true)
    await assistant.setSuggestionsPaused(true)
    meeting.utterances.append(Utterance(text: "新议题", start: 3, end: 4, source: .system, speaker: .remote))
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.count == 1)
    #expect(await assistant.snapshot().suggestionsPaused == true)
    #expect(await assistant.snapshot().assistance.count == 1)
}

@Test func emptyMeetingsDoNotInventMinutesOrContactTheModel() async {
    let assistant = MeetingAssistant(model: UnavailableAssistantModel())
    await assistant.observe(MeetingRecord(title: "空会议", mode: .online))
    let state = await assistant.snapshot()
    #expect(state.notes.isEmpty)
    #expect(state.updatedAt == nil)
    #expect(state.issue == nil)
}

private struct UnavailableAssistantModel: AssistantGenerating {
    struct Offline: Error {}
    func generate(_ context: AssistantContext) async throws -> AssistantOutput { throw Offline() }
}

@Test(.timeLimit(.minutes(1))) func lateAutonomousResultsCannotReplaceNewerMeetingContext() async throws {
    var meeting = MeetingRecord(title: "异步保护", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = GatedAssistantModel()
    let assistant = MeetingAssistant(model: model)
    let firstMeeting = meeting
    let old = Task { await assistant.observe(firstMeeting) }
    await model.waitForFirstRequest()
    meeting.utterances[0].text = "改为周一验收"
    await assistant.observe(meeting)
    await model.finishFirstRequest()
    await old.value
    #expect(await assistant.snapshot().notes.map(\.text) == ["改为周一验收"])
}

private actor GatedAssistantModel: AssistantGenerating {
    private var first: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var count = 0
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        count += 1
        if count == 1 {
            await withCheckedContinuation { continuation in
                first = continuation
                waiting?.resume()
                waiting = nil
            }
        }
        return AssistantOutput(notes: [NoteProposal(kind: .decision, text: context.meeting.utterances[0].text, utteranceIDs: [context.meeting.utterances[0].id])])
    }
    func waitForFirstRequest() async {
        if first != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func finishFirstRequest() { first?.resume(); first = nil }
}

@Test func minutesAndUserEditsSurviveReopeningTheLocalArchive() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    var meeting = MeetingRecord(title: "恢复纪要", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    try await archive.save(meeting)
    let model = FixedAssistantModel(output: AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五验收", utteranceIDs: [speech.id])]))
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.editNote(id, text: "周五验收，待测试确认")
    try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
    let reopened = try MeetingArchive(directory: directory)
    let restored = try await reopened.loadAssistant(for: meeting.id)
    #expect(restored.notes.first?.text == "周五验收，待测试确认")
    #expect(restored.notes.first?.isUserEdited == true)
    #expect(restored.notes.first?.revisions == ["周五验收"])
}

@Test(.timeLimit(.minutes(1))) func aNewManualQuestionCancelsTheOlderAnswerWithoutLosingContext() async throws {
    var meeting = MeetingRecord(title: "会中问答", mode: .online)
    let speech = Utterance(text: "周五验收、周一上线", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = GatedQuestionModel()
    let assistant = MeetingAssistant(model: model)
    let snapshot = meeting
    let old = Task { await assistant.ask("何时验收？", in: snapshot, selectedUtteranceID: speech.id) }
    await model.waitForFirstRequest()
    await assistant.ask("何时上线？", in: meeting, selectedUtteranceID: speech.id)
    await model.finishFirstRequest()
    await old.value
    let answers = await assistant.snapshot().conversation
    #expect(answers.count == 2)
    #expect(answers[0].status == .cancelled)
    #expect(answers[1].question == "何时上线？")
    #expect(answers[1].text == "周一上线")
    #expect(answers[1].utteranceIDs == [speech.id])
}

@Test func aCancelledQuestionCannotCancelAnAlreadyRunningQuestion() async throws {
    var meeting = MeetingRecord(title: "并发提问", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = GatedQuestionModel()
    let assistant = MeetingAssistant(model: model)
    let snapshot = meeting
    let active = Task { await assistant.ask("何时验收？", in: snapshot, selectedUtteranceID: speech.id) }
    await model.waitForFirstRequest()
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await assistant.ask("不应发送的问题", in: snapshot)
    }
    await cancelled.value
    await model.finishFirstRequest()
    await active.value
    let answers = await assistant.snapshot().conversation
    #expect(answers.count == 1)
    #expect(answers.first?.question == "何时验收？")
    #expect(answers.first?.status == .ready)
}

@Test func aLateCancellationForAnOlderQuestionDoesNotCancelTheNewOne() async throws {
    var meeting = MeetingRecord(title: "迟到取消", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let snapshot = meeting
    let model = GatedQuestionModel()
    let assistant = MeetingAssistant(model: model)
    let currentID = UUID()
    let active = Task { await assistant.ask("何时验收？", in: snapshot, selectedUtteranceID: speech.id, requestID: currentID) }
    await model.waitForFirstRequest()
    await assistant.cancelQuestion(requestID: UUID())
    await model.finishFirstRequest()
    await active.value
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .ready)
    #expect(answer.text == "周五验收")
}

private actor GatedQuestionModel: AssistantGenerating {
    private var first: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var count = 0
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        count += 1
        if count == 1 {
            await withCheckedContinuation { continuation in
                first = continuation; waiting?.resume(); waiting = nil
            }
        }
        return AssistantOutput(answer: AnswerProposal(text: context.question?.text == "何时上线？" ? "周一上线" : "周五验收", utteranceIDs: context.question?.selectedUtteranceID.map { [$0] } ?? [], status: .ready))
    }
    func waitForFirstRequest() async {
        if first != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func finishFirstRequest() { first?.resume(); first = nil }
}

@Test(.timeLimit(.minutes(1))) func anAnswerThatFinishesAfterItsMeetingSourceWasCorrectedIsStale() async throws {
    var meeting = MeetingRecord(title: "等待期间原话变化", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = GatedQuestionModel()
    let assistant = MeetingAssistant(model: model)
    await assistant.setPreferences(AssistantPreferences(minutesEnabled: false, questionsEnabled: false, remindersEnabled: false))
    let snapshot = meeting
    let pending = Task { await assistant.ask("何时验收？", in: snapshot, selectedUtteranceID: speech.id) }
    await model.waitForFirstRequest()
    meeting.utterances[0].text = "周一验收"
    await assistant.observe(meeting)
    await model.finishFirstRequest()
    await pending.value
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .stale)
    #expect(answer.sourceTexts?[speech.id] == "周五验收")
}

@Test func manualAnswersCarryTheSelectedKnowledgeVersionAndExcludeOtherDocuments() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付：周五验收、周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let selected = try await library.importFile(file)
    try "交付：明天上线".write(to: file, atomically: true, encoding: .utf8)
    _ = try await library.importFile(file)
    let assistant = MeetingAssistant(model: KnowledgeAnswerModel(), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [selected.id]))
    await assistant.ask("交付安排是什么？", in: MeetingRecord(title: "查资料", mode: .online))
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .ready)
    #expect(answer.text == "交付：周五验收、周一上线")
    #expect(answer.knowledge.map(\.documentID) == [selected.id])
    #expect(answer.knowledge.first?.version == 1)
    await assistant.setKnowledgeScope(KnowledgeScope())
    #expect(await assistant.snapshot().conversation.last?.status == .stale)
}

private struct KnowledgeAnswerModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        AssistantOutput(answer: AnswerProposal(text: context.knowledge.first?.text ?? "缺少资料", utteranceIDs: [], status: .ready, passageIDs: context.knowledge.map(\.id)))
    }
}

@Test func autonomousAdviceRetrievesSelectedKnowledgeAndPreservesItsCitation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周五验收、周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let selected = try await library.importFile(file)
    var meeting = MeetingRecord(title: "知识辅助", mode: .online)
    meeting.utterances = [Utterance(text: "交付安排是周五上线吗？", start: 0, end: 1, source: .system, speaker: .remote)]
    let assistant = MeetingAssistant(model: KnowledgeAdviceModel(), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [selected.id]))
    await assistant.observe(meeting)
    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.text == "交付安排：周五验收、周一上线")
    #expect(card.knowledge.first?.documentID == selected.id)
    #expect(card.status == .ready)
}

@Test func autonomousAdviceThatUsesDocumentsMustCarryTheirCitation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条件：测试通过并取得客户书面确认。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    var meeting = MeetingRecord(title: "自动建议引用护栏", mode: .online)
    meeting.utterances = [Utterance(text: "根据验收条款，周五能发布吗？", start: 0, end: 1, source: .system, speaker: .remote)]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(kind: .question, question: "周五能发布吗？", text: "需要测试通过并取得客户确认。", status: .ready,
                            utteranceIDs: meeting.utterances.map(\.id))
    ])), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.status == .insufficientEvidence)
    #expect(card.knowledge.isEmpty)
    #expect(card.text.contains("来源") || card.text.contains("依据"))
}

@Test func anAutomaticKnowledgeQuestionWithAnUnverifiedConclusionCannotBeShownReady() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。该条款未规定验收日。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let passage = try #require(try await library.search("按照验收条款，十二月四日能验收吗？", scope: KnowledgeScope(documentIDs: [document.id])).first)
    var meeting = MeetingRecord(title: "自动问题结论护栏", mode: .online)
    let speech = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(kind: .question, question: speech.text,
            text: "根据验收条款，十二月四日不能验收。目前没有客户书面确认。", status: .ready,
            utteranceIDs: [speech.id], passageIDs: [passage.id])
    ])), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.status == .insufficientEvidence)
    #expect(card.text.contains("待核对"))
    #expect(card.knowledge.map(\.id) == [passage.id])
}

@Test func anAutomaticKnowledgeAnswerKeepsEveryExplicitPrerequisiteFromTheCitedPassage() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收前提.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let passage = try #require(try await library.search("按照验收条款，周五能验收吗？", scope: KnowledgeScope(documentIDs: [document.id])).first)
    var meeting = MeetingRecord(title: "自动问题前提完整性", mode: .online)
    let question = Utterance(text: "按照验收条款，周五能验收吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(kind: .question, question: question.text,
            text: "目前没有客户书面确认，周五能否验收尚不确定。", status: .ready,
            utteranceIDs: [question.id], passageIDs: [passage.id])
    ])), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first)
    #expect(card.status == .insufficientEvidence)
    #expect(card.text.contains("测试"))
    #expect(card.text.contains("确认"))
}

@Test func aFocusedAutomaticQuestionWithoutKnowledgeCitationCannotBeShownReady() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    var meeting = MeetingRecord(title: "自动补查引用护栏", mode: .online)
    let question = Utterance(text: "按照验收条款，周五能验收吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(model: MissingAutomaticCitationModel(), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .insufficientEvidence)
    #expect(card.knowledge.isEmpty)
    #expect(card.text.contains("引用") || card.text.contains("依据"))
}

private struct MissingAutomaticCitationModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        guard let selected = context.meeting.utterances.first else { return AssistantOutput() }
        if context.question == nil { return AssistantOutput() }
        return AssistantOutput(answer: AnswerProposal(
            text: "根据验收条款，周五可以验收，前提是测试通过并取得客户书面确认。",
            utteranceIDs: [selected.id], status: .ready, passageIDs: []
        ))
    }
}

@Test func aFocusedAutomaticQuestionWithAnUnverifiedKnowledgeConclusionCannotBeShownReady() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("验收条款.txt")
    try "验收条款：测试通过并取得客户书面确认后才可验收。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let passage = try #require(try await library.search("按照验收条款，周五能验收吗？", scope: KnowledgeScope(documentIDs: [document.id])).first)
    var meeting = MeetingRecord(title: "自动补查结论护栏", mode: .online)
    let question = Utterance(text: "按照验收条款，周五能验收吗？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(model: UnverifiedAutomaticConclusionModel(passageID: passage.id), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .insufficientEvidence)
    #expect(card.knowledge.isEmpty == false)
    #expect(card.text.contains("待核对"))
}

private struct UnverifiedAutomaticConclusionModel: AssistantGenerating {
    let passageID: UUID

    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        guard let selected = context.meeting.utterances.first else { return AssistantOutput() }
        if context.question == nil { return AssistantOutput() }
        return AssistantOutput(answer: AnswerProposal(
            text: "根据验收条款，周五可以验收，测试通过并取得客户书面确认。",
            utteranceIDs: [selected.id], status: .ready, passageIDs: [passageID]
        ))
    }
}

@Test func aFocusedAutomaticQuestionCannotSelectAnUnprioritizedKnowledgeConflict() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let firstFile = root.appendingPathComponent("条款A.txt")
    let secondFile = root.appendingPathComponent("条款B.txt")
    try "验收条款 A：测试通过并取得客户书面确认后才可验收。未注明优先级。".write(to: firstFile, atomically: true, encoding: .utf8)
    try "补充验收条款 B：只要测试通过即可验收。未注明签署日期或优先级。".write(to: secondFile, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let first = try await library.importFile(firstFile)
    let second = try await library.importFile(secondFile)
    let passages = try await library.search("两份条款现在应按哪份执行？", scope: KnowledgeScope(documentIDs: [first.id, second.id]))
    let firstPassage = try #require(passages.first { $0.documentID == first.id })
    let secondPassage = try #require(passages.first { $0.documentID == second.id })
    var meeting = MeetingRecord(title: "自动补查冲突护栏", mode: .online)
    let question = Utterance(text: "两份条款现在应按哪份执行？", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [question]
    let assistant = MeetingAssistant(
        model: ConflictingFocusedAnswerModel(passageIDs: [firstPassage.id, secondPassage.id]),
        knowledgeLibrary: library
    )
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [first.id, second.id]))

    await assistant.observe(meeting)

    let card = try #require(await assistant.snapshot().assistance.first { $0.kind == .question })
    #expect(card.status == .insufficientEvidence)
    #expect(card.text.contains("优先级") || card.text.contains("不能确定"))
}

@Test func aConflictAnswerRetainsEveryRelevantSourceWhenTheModelCitesOnlyOne() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let firstFile = root.appendingPathComponent("条款A.txt")
    let secondFile = root.appendingPathComponent("条款B.txt")
    try "验收条款 A：测试通过并取得客户书面确认后才可验收。未注明优先级。".write(to: firstFile, atomically: true, encoding: .utf8)
    try "补充验收条款 B：只要测试通过即可验收。未注明签署日期或优先级。".write(to: secondFile, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let first = try await library.importFile(firstFile)
    let second = try await library.importFile(secondFile)
    let passages = try await library.search("两份验收条款对于客户书面确认的要求是否一致？现在应按哪份执行？", scope: KnowledgeScope(documentIDs: [first.id, second.id]))
    let cited = try #require(passages.first { $0.documentID == first.id })
    var meeting = MeetingRecord(title: "冲突引用完整性", mode: .online)
    meeting.utterances = [Utterance(text: "两份验收条款现在应按哪份执行？", start: 0, end: 2, source: .system, speaker: .remote)]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(answer: AnswerProposal(
        text: "两份资料的要求不一致，不能确定应按哪份执行。", utteranceIDs: [meeting.utterances[0].id], status: .insufficientEvidence,
        passageIDs: [cited.id]))), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [first.id, second.id]))
    await assistant.ask(meeting.utterances[0].text, in: meeting)
    let answer = try #require(await assistant.snapshot().conversation.last)
    #expect(answer.status == .insufficientEvidence)
    #expect(Set(answer.knowledge.map(\.documentID)) == Set([first.id, second.id]))
    #expect(answer.text.contains("书面确认"))
    #expect(answer.text.contains("只要测试通过"))
}

private struct ConflictingFocusedAnswerModel: AssistantGenerating {
    let passageIDs: [UUID]

    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        guard let selected = context.meeting.utterances.first else { return AssistantOutput() }
        if context.question == nil { return AssistantOutput() }
        return AssistantOutput(answer: AnswerProposal(
            text: "两份条款不一致，目前应按补充验收条款 B 执行。",
            utteranceIDs: [selected.id], status: .ready, passageIDs: passageIDs
        ))
    }
}

private struct KnowledgeAdviceModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        AssistantOutput(assistance: [AssistanceProposal(kind: .question, question: "周五上线吗？", text: context.knowledge.first?.text ?? "缺少资料", status: .ready, utteranceIDs: context.meeting.utterances.map(\.id), passageIDs: context.knowledge.map(\.id))])
    }
}

@Test func updatingKnowledgeMarksExistingAnswersAndAdviceStaleWithoutChangingTheirCitations() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let manual = MeetingAssistant(model: KnowledgeAnswerModel(), knowledgeLibrary: library)
    let automatic = MeetingAssistant(model: KnowledgeAdviceModel(), knowledgeLibrary: library)
    var meeting = MeetingRecord(title: "已生成结果更新", mode: .online)
    meeting.utterances = [Utterance(text: "交付安排是什么？", start: 0, end: 1, source: .system, speaker: .remote)]
    for assistant in [manual, automatic] { await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id])) }
    await manual.ask("交付安排是什么？", in: meeting)
    await automatic.observe(meeting)
    #expect(await manual.snapshot().conversation.last?.status == .ready)
    #expect(await automatic.snapshot().assistance.last?.status == .ready)
    try "交付安排：周二上线".write(to: file, atomically: true, encoding: .utf8)
    _ = try await library.importFile(file, replacing: document.id)
    await manual.refreshKnowledgeSources()
    await automatic.refreshKnowledgeSources()
    #expect(await manual.snapshot().conversation.last?.status == .stale)
    #expect(await automatic.snapshot().assistance.last?.status == .stale)
    #expect(await manual.snapshot().conversation.last?.knowledge.first?.version == 1)
    #expect(await automatic.snapshot().assistance.last?.knowledge.first?.text == "交付安排：周一上线")
}

@Test func removingACitedDocumentMarksAnInsufficientAnswerForReview() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线，待测试确认。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let assistant = MeetingAssistant(model: InsufficientKnowledgeAnswerModel(), knowledgeLibrary: library)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    await assistant.ask("交付安排是什么？", in: MeetingRecord(title: "资料待核对", mode: .online))
    let before = try #require(await assistant.snapshot().conversation.last)
    #expect(before.status == .insufficientEvidence)
    #expect(before.knowledge.first?.documentID == document.id)
    try await library.remove(document.id)
    await assistant.refreshKnowledgeSources()
    let after = try #require(await assistant.snapshot().conversation.last)
    #expect(after.status == .stale)
    #expect(after.knowledge.first?.documentID == document.id)
}

private struct InsufficientKnowledgeAnswerModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        AssistantOutput(answer: AnswerProposal(text: "资料提到周一上线，但仍需确认测试。", utteranceIDs: [], status: .insufficientEvidence, passageIDs: context.knowledge.map(\.id)))
    }
}

@Test func changingKnowledgeScopeMarksAnInsufficientAnswerForReview() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线，待测试确认。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    let assistant = MeetingAssistant(model: InsufficientKnowledgeAnswerModel(), knowledgeLibrary: library)
    await assistant.ask("交付安排是什么？", in: MeetingRecord(title: "资料范围变化", mode: .online))
    #expect(await assistant.snapshot().conversation.last?.status == .insufficientEvidence)
    await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
    #expect(await assistant.snapshot().conversation.last?.status == .stale)
}

@Test func confirmingATaskDoesNotMarkItCompletedOrInventAnOwner() async throws {
    var meeting = MeetingRecord(title: "待办确认", mode: .online)
    let speech = Utterance(text: "我周五前完成测试", start: 0, end: 2, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "完成测试", utteranceIDs: [speech.id], ownerUtteranceID: speech.id, due: "周五前")
    ])))
    await assistant.observe(meeting)
    let task = try #require(await assistant.snapshot().notes.first)
    #expect(task.ownerUtteranceID == speech.id)
    #expect(task.due == "周五前")
    try await assistant.updateTask(task.id, ownerUtteranceID: nil, due: "下周一（待核实）", confirmed: true, completed: false)
    let confirmed = try #require(await assistant.snapshot().notes.first)
    #expect(confirmed.isConfirmed)
    #expect(!confirmed.isCompleted)
    #expect(confirmed.ownerUtteranceID == nil)
    #expect(confirmed.due == "下周一（待核实）")
}

@Test func aLateDiskSaveCannotOverwriteANewerUserRevision() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "保存顺序", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    try await archive.save(meeting)
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五验收", utteranceIDs: [speech.id])])))
    await assistant.observe(meeting)
    let older = await assistant.snapshot()
    let id = try #require(older.notes.first?.id)
    try await assistant.editNote(id, text: "周五验收，待确认")
    try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
    do { try await archive.saveAssistant(older, for: meeting.id) } catch {}
    #expect(try await archive.loadAssistant(for: meeting.id).notes.first?.text == "周五验收，待确认")
}

@Test func twoTasksFromOneUtteranceStaySeparateAcrossAutonomousUpdates() async {
    var meeting = MeetingRecord(title: "两项待办", mode: .online)
    let speech = Utterance(text: "我负责测试，也负责发布文档", start: 0, end: 2, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "完成测试", utteranceIDs: [speech.id]),
        NoteProposal(kind: .action, text: "更新发布文档", utteranceIDs: [speech.id])
    ])))
    await assistant.observe(meeting)
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.map(\.text) == ["完成测试", "更新发布文档"])
}

@Test func changingAConfirmedMinuteRequiresReviewBeforeItIsConfirmedAgain() async throws {
    var meeting = MeetingRecord(title: "确认版本", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五验收", utteranceIDs: [speech.id])])))
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(id)
    try await assistant.editNote(id, text: "验收时间待确认")
    #expect(await assistant.snapshot().notes.first?.isConfirmed == false)
    #expect(await assistant.snapshot().notes.first?.isUserEdited == true)
}

@Test func markingAFollowUpAsAskedDoesNotResolveIt() async throws {
    var meeting = MeetingRecord(title: "追问状态", mode: .online)
    let speech = Utterance(text: "还不知道什么时候测试完", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [AssistanceProposal(kind: .followUp, question: "测试何时完成？", text: "建议确认测试条件", status: .ready, utteranceIDs: [speech.id])])) )
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().assistance.first?.id)
    await assistant.markAsked(id)
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().assistance.first?.isAsked == true)
    #expect(await assistant.snapshot().assistance.first?.status == .ready)
    #expect(await assistant.snapshot().assistance.count == 1)
}

@Test func disablingMinutesStillAllowsExplicitQuestionsAndLessModeFiltersRoutineSuggestions() async {
    var meeting = MeetingRecord(title: "独立辅助开关", mode: .online)
    let speech = Utterance(text: "周五能发布吗？验收还没完成", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(
        notes: [NoteProposal(kind: .openQuestion, text: "发布条件待确认", utteranceIDs: [speech.id])],
        assistance: [
            AssistanceProposal(kind: .question, question: "周五能发布吗？", text: "还需验收", status: .ready, utteranceIDs: [speech.id]),
            AssistanceProposal(kind: .reminder, question: "验收未完成", text: "请核对条件", status: .ready, utteranceIDs: [speech.id], priority: .important),
            AssistanceProposal(kind: .followUp, question: "是否再讨论一次？", text: "一般建议", status: .ready, utteranceIDs: [speech.id])
        ])))
    await assistant.setPreferences(AssistantPreferences(minutesEnabled: false, distraction: .less))
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.isEmpty)
    #expect(await assistant.snapshot().assistance.map(\.question) == ["周五能发布吗？", "验收未完成"])
}

@Test func importantAssistanceKeepsPriorityForPresentationAndPersistence() async throws {
    var meeting = MeetingRecord(title: "重要提醒优先级", mode: .online)
    let speech = Utterance(text: "客户确认还没有拿到", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(assistance: [
        AssistanceProposal(kind: .reminder, question: "客户确认仍缺失", text: "请先核对书面确认", status: .ready,
            utteranceIDs: [speech.id], priority: .important)
    ])))

    await assistant.observe(meeting)
    let state = await assistant.snapshot()
    #expect(state.assistance.first?.priority == .important)
    let restored = try JSONDecoder().decode(AssistantState.self, from: JSONEncoder().encode(state))
    #expect(restored.assistance.first?.priority == .important)
}

@Test func turningOffAllAutonomousFeaturesStopsBackgroundModelRequests() async {
    var meeting = MeetingRecord(title: "关闭自主辅助", mode: .online)
    meeting.utterances = [Utterance(text: "正在讨论", start: 0, end: 1, source: .system, speaker: .remote)]
    let assistant = MeetingAssistant(model: UnavailableAssistantModel())
    await assistant.setPreferences(AssistantPreferences(minutesEnabled: false, questionsEnabled: false, remindersEnabled: false))
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().issue == nil)
    #expect(await assistant.snapshot().updatedAt == nil)
}

@Test func correctingTheOriginalSpeechMarksItsConfirmedMinuteForReview() async throws {
    var meeting = MeetingRecord(title: "原话修正", mode: .online)
    let speech = Utterance(text: "周五上线", start: 0, end: 1, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五上线", utteranceIDs: [speech.id])])))
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(id)
    meeting.utterances[0].text = "周五验收，不是上线"
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.first?.text == "周五上线")
    #expect(await assistant.snapshot().notes.first?.needsReview == true)
    #expect(await assistant.snapshot().notes.first?.isConfirmed == false)
    try await assistant.editNote(id, text: "周五验收，上线时间未定")
    try await assistant.confirmNote(id)
    #expect(await assistant.snapshot().notes.first?.needsReview == false)
}

@Test func aCorrectedSourceCannotSilentlyReplaceAPreviouslyConfirmedMinute() async throws {
    var meeting = MeetingRecord(title: "已确认内容保护", mode: .online)
    let speech = Utterance(text: "周五上线", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = SequencedAssistantModel(outputs: [
        AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五上线", utteranceIDs: [speech.id])]),
        AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五验收，上线时间未定", utteranceIDs: [speech.id])])
    ])
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(id)
    meeting.utterances[0].text = "周五验收，不是上线"
    await assistant.observe(meeting)
    let note = try #require(await assistant.snapshot().notes.first)
    #expect(note.text == "周五上线")
    #expect(note.needsReview)
    #expect(!note.isConfirmed)
    #expect(note.proposedUpdate?.text == "周五验收，上线时间未定")
}

@Test func reconfirmingARestoredTaskPinsTheReviewedSpeechWithoutCompletingTheTask() async throws {
    var meeting = MeetingRecord(title: "重新审阅待办", mode: .online)
    let speech = Utterance(text: "我周五交付", start: 0, end: 2, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    let first = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "周五交付", utteranceIDs: [speech.id])
    ])))
    await first.observe(meeting)
    let id = try #require(await first.snapshot().notes.first?.id)
    try await first.confirmNote(id)
    await first.setPreferences(AssistantPreferences(minutesEnabled: false, questionsEnabled: false, remindersEnabled: false))
    meeting.utterances[0].text = "改成周一交付"
    await first.observe(meeting)
    let restored = MeetingAssistant(model: UnavailableAssistantModel(), initialState: await first.snapshot(), initialMeeting: meeting)
    try await restored.updateTask(id, ownerUtteranceID: speech.id, due: "周一", confirmed: true, completed: false)
    let task = try #require(await restored.snapshot().notes.first)
    #expect(task.isConfirmed)
    #expect(!task.needsReview)
    #expect(!task.isCompleted)
    #expect(task.sourceTexts?[speech.id] == "改成周一交付")
    await restored.observe(meeting)
    #expect(await restored.snapshot().notes.first?.isConfirmed == true)
}

@Test func changingATaskOwnerAndDueDateKeepsThePreviousFieldsAfterReopening() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "待办修订记录", mode: .online)
    let speech = Utterance(text: "我周五交付", start: 0, end: 2, source: .microphone, speaker: .you)
    meeting.utterances = [speech]
    try await archive.save(meeting)
    let assistant = MeetingAssistant(model: FixedAssistantModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "交付报告", utteranceIDs: [speech.id], ownerUtteranceID: speech.id, due: "周五")
    ])))
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.updateTask(id, ownerUtteranceID: nil, due: "周一（待核实）", confirmed: false, completed: false)
    try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
    let note = try #require(try await MeetingArchive(directory: root).loadAssistant(for: meeting.id).notes.first)
    let prior = try #require(note.revisionHistory.first)
    #expect(prior.text == "交付报告")
    #expect(prior.ownerUtteranceID == speech.id)
    #expect(prior.due == "周五")
    #expect(prior.utteranceIDs == [speech.id])
    #expect(!prior.isCompleted)
    #expect(note.ownerUtteranceID == nil)
    #expect(note.due == "周一（待核实）")
}

@Test func dismissingAProposedNoteUpdateKeepsTheUserRevisionAndClearsPendingMerge() async throws {
    var meeting = MeetingRecord(title: "暂不合并更新", mode: .online)
    let speech = Utterance(text: "周五验收", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let model = SequencedAssistantModel(outputs: [
        AssistantOutput(notes: [NoteProposal(kind: .decision, text: "周五验收", utteranceIDs: [speech.id])]),
        AssistantOutput(notes: [NoteProposal(kind: .decision, text: "改为周一验收", utteranceIDs: [speech.id])])
    ])
    let assistant = MeetingAssistant(model: model)
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.editNote(id, text: "先完成性能验证再验收")
    meeting.utterances.append(Utterance(text: "下周一验收", start: 3, end: 5, source: .system, speaker: .remote))
    await assistant.observe(meeting)
    #expect(await assistant.snapshot().notes.first?.proposedUpdate?.text == "改为周一验收")
    try await assistant.dismissNoteUpdate(id)
    let note = try #require(await assistant.snapshot().notes.first)
    #expect(note.text == "先完成性能验证再验收")
    #expect(note.proposedUpdate == nil)
}
