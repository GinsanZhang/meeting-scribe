import Foundation
import Combine
import Testing
import MeetingScribeCore
@testable import MeetingScribe

@MainActor @Test func aLongMeetingRemainsResponsiveWhileAnAnswerIsPending() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("Meetings")
    let archive = try MeetingArchive(directory: directory)
    var meeting = MeetingRecord(title: "合成长会议", mode: .online)
    meeting.phase = .review
    meeting.utterances = (0..<400).map { index in
        Utterance(text: "合成发言 \(index)", start: Double(index), end: Double(index + 1), source: .microphone, speaker: .you)
    }
    try await archive.save(meeting)
    let model = DelayedAssistant()
    let session = MeetingSession(storageDirectory: directory, assistantModel: model)
    #expect(await session.reviewMeeting(meeting.id))
    session.ask("会议讨论了什么？")
    await model.waitUntilAsked()
    #expect(session.isAsking)
    session.audioLevels.levels[.microphone] = 0.5
    #expect(session.audioLevels.levels[.microphone] == 0.5)
    await model.release()
    for _ in 0..<100 where session.isAsking { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!session.isAsking)
    #expect(session.assistantState.conversation.last?.status == .insufficientEvidence)
}

private actor DelayedAssistant: AssistantGenerating {
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        guard context.question != nil else { return AssistantOutput() }
        await withCheckedContinuation { pending in
            continuation = pending
            waiting.forEach { $0.resume() }
            waiting.removeAll()
        }
        return AssistantOutput(answer: AnswerProposal(text: "需要更多会议依据才能确认。", utteranceIDs: [], status: .insufficientEvidence))
    }
    func waitUntilAsked() async {
        if continuation == nil { await withCheckedContinuation { waiting.append($0) } }
    }
    func release() { continuation?.resume(); continuation = nil }
}

@MainActor @Test func cancellingAndImmediatelyAskingAgainKeepsTheNewAnswer() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var meeting = MeetingRecord(title: "连续提问", mode: .online)
    meeting.phase = .review
    try await archive.save(meeting)
    let model = FirstQuestionWaits()
    let session = MeetingSession(storageDirectory: root, assistantModel: model)
    #expect(await session.reviewMeeting(meeting.id))
    session.ask("旧问题")
    await model.waitUntilFirstStarts()
    session.cancelQuestion()
    session.ask("新问题")
    for _ in 0..<100 where session.isAsking { try await Task.sleep(for: .milliseconds(10)) }
    await model.releaseFirst()
    for _ in 0..<100 where session.assistantState.conversation.last?.question != "新问题" {
        try await Task.sleep(for: .milliseconds(10))
    }
    let latest = try #require(session.assistantState.conversation.last)
    #expect(latest.question == "新问题")
    #expect(latest.status == .insufficientEvidence)
    #expect(!session.isAsking)
}

@MainActor @Test func switchingMeetingsKeepsLateAnswersOutOfTheNewMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var first = MeetingRecord(title: "第一场", mode: .online)
    var second = MeetingRecord(title: "第二场", mode: .online)
    first.phase = .review
    second.phase = .review
    try await archive.save(first)
    try await archive.save(second)
    let model = FirstQuestionWaits()
    let session = MeetingSession(storageDirectory: root, assistantModel: model)
    #expect(await session.reviewMeeting(first.id))
    session.ask("旧问题")
    await model.waitUntilFirstStarts()
    for _ in 0..<100 where session.hasUnsavedChanges { try await Task.sleep(for: .milliseconds(10)) }
    #expect(await session.reviewMeeting(second.id))
    session.ask("新问题")
    for _ in 0..<100 where session.isAsking { try await Task.sleep(for: .milliseconds(10)) }
    await model.releaseFirst()
    for _ in 0..<100 where session.assistantState.conversation.last?.question != "新问题" {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.record?.id == second.id)
    #expect(session.assistantState.conversation.map(\.question) == ["新问题"])
    #expect(session.assistantState.conversation.last?.status == .insufficientEvidence)
    for _ in 0..<100 {
        if try await archive.loadAssistant(for: first.id).conversation.last?.status == .cancelled { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let firstAnswer = try #require(try await archive.loadAssistant(for: first.id).conversation.last)
    #expect(firstAnswer.question == "旧问题")
    #expect(firstAnswer.status == .cancelled)
}

@MainActor @Test func anUnsubmittedMinuteEditBlocksSwitchingMeetings() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var first = MeetingRecord(title: "正在编辑", mode: .online)
    var second = MeetingRecord(title: "另一场", mode: .online)
    first.phase = .review
    second.phase = .review
    try await archive.save(first)
    try await archive.save(second)
    let session = MeetingSession(storageDirectory: root)
    #expect(await session.reviewMeeting(first.id))
    let editorID = UUID()
    session.setEditorDirty(editorID, true)
    #expect(session.hasUnsavedChanges)
    #expect(!session.canStart)
    session.newMeeting()
    #expect(session.record?.id == first.id)
    #expect(session.issue?.contains("编辑") == true)
    #expect(await !session.reviewMeeting(second.id))
    #expect(session.record?.id == first.id)
    await session.archiveMeeting(first.id)
    #expect(try await archive.load(first.id).phase == .review)
    session.setEditorDirty(editorID, false)
    #expect(await session.reviewMeeting(second.id))
}

private actor FirstQuestionWaits: AssistantGenerating {
    private var first: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        if context.question?.text == "旧问题" {
            await withCheckedContinuation { continuation in
                first = continuation
                waiters.forEach { $0.resume() }
                waiters.removeAll()
            }
        }
        return AssistantOutput(answer: AnswerProposal(text: "需要更多会议依据才能确认。", utteranceIDs: [], status: .insufficientEvidence))
    }
    func waitUntilFirstStarts() async {
        if first == nil { await withCheckedContinuation { waiters.append($0) } }
    }
    func releaseFirst() { first?.resume(); first = nil }
}

@MainActor @Test func refreshingUnchangedHistoryAndKnowledgeDoesNotRepublishState() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("Meetings")
    let archive = try MeetingArchive(directory: directory)
    var meeting = MeetingRecord(title: "已归档会议", mode: .online, background: "背景", goals: "目标")
    meeting.phase = .review
    meeting.utterances = [Utterance(text: "周五确认", start: 0, end: 1, source: .system, speaker: .remote)]
    try await archive.save(meeting)
    let stateJSON: [String: Any] = [
        "revision": 3,
        "notes": [[
            "id": UUID().uuidString,
            "kind": "topic",
            "text": "已有纪要",
            "utteranceIDs": [meeting.utterances[0].id.uuidString]
        ]]
    ]
    let state = try JSONDecoder().decode(AssistantState.self, from: JSONSerialization.data(withJSONObject: stateJSON))
    try await archive.saveAssistant(state, for: meeting.id)

    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("Knowledge"))
    _ = try await library.createProject(name: "默认项目")
    let session = MeetingSession(storageDirectory: directory)
    #expect(await session.reviewMeeting(meeting.id))
    await session.refreshHistory()
    await session.refreshKnowledge()

    var changes = 0
    let observation = session.objectWillChange.sink { _ in changes += 1 }
    defer { observation.cancel() }
    for _ in 0..<5 {
        await session.refreshHistory()
        await session.refreshKnowledge()
    }
    #expect(changes == 0)
}
