import Foundation
import Testing
import MeetingScribeCore

@Test func linkingAMeetingSpeakerUpdatesOnlyThatGroupAndCanBeUndoneAfterRestart() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    var meeting = MeetingRecord(title: "身份关联", mode: .inPerson)
    let speakerOne = SpeakerIdentity(id: "speaker-1", name: "说话人 1")
    let speakerTwo = SpeakerIdentity(id: "speaker-2", name: "说话人 2")
    meeting.utterances = [
        Utterance(text: "先验收", start: 0, end: 1, source: .microphone, speaker: speakerTwo),
        Utterance(text: "再上线", start: 1, end: 2, source: .microphone, speaker: speakerOne),
        Utterance(text: "我负责测试", start: 2, end: 3, source: .microphone, speaker: speakerTwo)
    ]
    let linked = try await directory.associate(meeting, utteranceID: meeting.utterances[0].id, contactID: contact.id, scope: .meetingSpeaker)
    #expect(linked.affectedCount == 2)
    #expect(linked.record.utterances.map(\.speaker.name) == ["陈宇", "说话人 1", "陈宇"])
    let reopened = try SpeakerDirectory(directory: root)
    #expect(await reopened.resolve(meeting).utterances[2].speaker.name == "陈宇")
    let undone = try await reopened.undo(linked.undoID, in: linked.record)
    #expect(undone.utterances.map(\.speaker.name) == ["说话人 2", "说话人 1", "说话人 2"])
}

@Test func aMixedSpeakerGroupCanBeSplitBySelectingSpecificUtterances() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    var meeting = MeetingRecord(title: "拆分混合分组", mode: .inPerson)
    let mixed = SpeakerIdentity(id: "mixed", name: "说话人 1")
    meeting.utterances = (0..<3).map { Utterance(text: "片段 \($0)", start: Double($0), end: Double($0 + 1), source: .microphone, speaker: mixed) }
    let ids: Set<UUID> = [meeting.utterances[0].id, meeting.utterances[2].id]
    let split = try await directory.associate(meeting, utteranceID: meeting.utterances[0].id, contactID: contact.id, scope: .selectedUtterances(ids))
    #expect(split.affectedCount == 2)
    #expect(split.record.utterances.map(\.speaker.name) == ["陈宇", "说话人 1", "陈宇"])
    var continued = meeting
    continued.utterances.append(Utterance(text: "新的发言", start: 3, end: 4, source: .microphone, speaker: mixed))
    #expect(await directory.resolve(continued).utterances.last?.speaker.name == "说话人 1")
}

@Test func aReplacedSpeechCitationRetainsItsAssociatedSpeakerAndSupportsUndo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    var workspace = MeetingWorkspace(title: "原话身份保留", mode: .inPerson)
    try workspace.start(at: Date())
    let person = SpeakerIdentity(id: "speaker-2", name: "说话人 2")
    let original = Utterance(text: "我负责测试", start: 0, end: 3, source: .microphone, speaker: person)
    try workspace.append(original)
    let linked = try await directory.associate(workspace.record, utteranceID: original.id, contactID: contact.id, scope: .meetingSpeaker)
    try workspace.retireSpeech([original.id])
    try workspace.append(Utterance(text: "我负责测试并提交报告", start: 0, end: 5, source: .microphone, speaker: person))
    let resolved = await directory.resolve(workspace.record)
    #expect(resolved.utterances.first?.speaker.name == "陈宇")
    #expect(resolved.speechEvidence(for: original.id).utterance?.speaker.name == "陈宇")
    let undone = try await directory.undo(linked.undoID, in: resolved)
    #expect(undone.speechEvidence(for: original.id).utterance?.speaker.name == "说话人 2")
}

@Test func rememberedVoicesReturnOnlyUnconfirmedCandidatesAndForgettingStopsFutureMatches() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let reference = VoiceObservation(embedding: [1, 0, 0], modelID: "fixture-speaker-v1", duration: 5, rms: 0.1, hasOverlap: false)
    let saved = try await directory.rememberVoice(for: contact.id, observation: reference)
    let reopened = try SpeakerDirectory(directory: root)
    let candidate = try #require(await reopened.matchVoice(VoiceObservation(embedding: [0.99, 0.02, 0], modelID: "fixture-speaker-v1", duration: 4, rms: 0.1, hasOverlap: false)))
    #expect(candidate.contact.id == contact.id)
    #expect(candidate.requiresConfirmation)
    try await reopened.forgetVoice(saved.id)
    #expect(await reopened.matchVoice(reference) == nil)
    #expect(await reopened.contacts().map(\.name) == ["陈宇"])
}

@Test func aSingleRememberedVoiceNeedsHighConfidenceBeforeSuggestingAnIdentity() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let reference = VoiceObservation(embedding: [1, 0, 0], modelID: "fixture-speaker-v1", duration: 5, rms: 0.1, hasOverlap: false)
    _ = try await directory.rememberVoice(for: contact.id, observation: reference)

    let lookalike = VoiceObservation(
        embedding: [0.966, 0.258, 0], modelID: "fixture-speaker-v1", duration: 4, rms: 0.1, hasOverlap: false
    )
    #expect(await directory.matchVoice(lookalike) == nil)
}

@Test func unsuitableVoiceReferencesAreRejectedWithoutSavingAMemory() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let cases = [
        VoiceObservation(embedding: [1, 0], modelID: "v1", duration: 1, rms: 0.1, hasOverlap: false),
        VoiceObservation(embedding: [1, 0], modelID: "v1", duration: 5, rms: 0.001, hasOverlap: false),
        VoiceObservation(embedding: [1, 0], modelID: "v1", duration: 5, rms: 0.1, hasOverlap: true),
        VoiceObservation(embedding: [1, 0], modelID: "v1", duration: 5, rms: 0.3, hasOverlap: false, clippedFraction: 0.2)
    ]
    for observation in cases {
        do { _ = try await directory.rememberVoice(for: contact.id, observation: observation); Issue.record("低质量参考被记住") }
        catch VoiceReferenceError.insufficientQuality {}
    }
    #expect(await directory.rememberedVoices().isEmpty)
}

@Test func permanentlyDeletedMeetingAssociationsArePurgedWithoutTouchingOtherMeetings() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let firstID = UUID()
    let secondID = UUID()
    let firstSpeaker = SpeakerIdentity(id: "speaker-first", name: "说话人 1")
    let secondSpeaker = SpeakerIdentity(id: "speaker-second", name: "说话人 2")
    var first = MeetingRecord(id: firstID, title: "已删除会议", mode: .inPerson)
    first.utterances = [Utterance(text: "第一场", start: 0, end: 3, source: .microphone, speaker: firstSpeaker)]
    var second = MeetingRecord(id: secondID, title: "保留会议", mode: .inPerson)
    second.utterances = [Utterance(text: "第二场", start: 0, end: 3, source: .microphone, speaker: secondSpeaker)]
    _ = try await directory.associate(first, utteranceID: first.utterances[0].id, contactID: contact.id, scope: .meetingSpeaker)
    _ = try await directory.associate(second, utteranceID: second.utterances[0].id, contactID: contact.id, scope: .meetingSpeaker)

    try await directory.removeAssociations(for: firstID)

    #expect(await directory.resolve(first).utterances[0].speaker.name == "说话人 1")
    #expect(await directory.resolve(second).utterances[0].speaker.name == "陈宇")
    let reopened = try SpeakerDirectory(directory: root)
    #expect(await reopened.resolve(first).utterances[0].speaker.name == "说话人 1")
    #expect(await reopened.resolve(second).utterances[0].speaker.name == "陈宇")
}

@Test func aFailedDirectoryWriteDoesNotLeaveAnUnsavedContactInMemory() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("directory")
    let directory = try SpeakerDirectory(directory: folder)
    _ = try await directory.createContact(name: "已保存的联系人")
    // A real filesystem outage at the storage boundary, without mocking the directory.
    try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("backup"))
    try Data("不可写入目录".utf8).write(to: folder)
    do { _ = try await directory.createContact(name: "未保存的联系人"); Issue.record("写入异常未报告") } catch {}
    #expect(await directory.contacts().map(\.name) == ["已保存的联系人"])
}
