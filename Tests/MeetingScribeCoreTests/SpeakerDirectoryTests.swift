import Foundation
import Testing
import MeetingScribeCore

@Test func remoteVoiceMatchesOnlySuggestKnownContactsInTheActiveAccountAndGroup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let other = try await directory.createContact(name: "李明")
    _ = try await directory.rememberRemoteVoice(contactID: contact.id, providerAccount: "account-a", remoteID: "voice-a", groupID: "meeting_scribe")
    _ = try await directory.rememberRemoteVoice(contactID: other.id, providerAccount: "account-b", remoteID: "voice-b", groupID: "meeting_scribe")
    let service = StubRemoteMatcher(matches: [RemoteVoiceMatch(voiceprintID: "voice-b", score: 99), RemoteVoiceMatch(voiceprintID: "voice-a", score: 88), RemoteVoiceMatch(voiceprintID: "unknown", score: 100)])
    let candidates = try await directory.remoteVoiceCandidates(samples: [0.2], groupID: "meeting_scribe", using: service)
    #expect(candidates.count == 1)
    #expect(candidates.first?.contact.id == contact.id)
    #expect(candidates.first?.score == 88)
    #expect(candidates.first?.requiresConfirmation == true)
}

private actor StubRemoteMatcher: RemoteVoiceMatching {
    let providerAccount = "account-a"
    let matches: [RemoteVoiceMatch]
    private(set) var calls = 0
    init(matches: [RemoteVoiceMatch]) { self.matches = matches }
    func match(samples: [Float], groupID: String) async throws -> [RemoteVoiceMatch] { calls += 1; return matches }
}

@Test func matchingSkipsTheServiceWhenThereAreNoReferencesInTheSelectedGroup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let service = StubRemoteMatcher(matches: [])
    let candidates = try await directory.remoteVoiceCandidates(samples: [0.2], groupID: "meeting_scribe", using: service)
    #expect(candidates.isEmpty)
    #expect(await service.calls == 0)
}

@Test func registeringARemoteVoiceKeepsTheContactMappingAcrossRestart() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let service = StubRemoteVoiceService(failDelete: false)
    let reference = try await directory.enrollRemoteVoice(contactID: contact.id, samples: [0.2], groupID: "meeting_scribe", using: service)
    let reopened = try SpeakerDirectory(directory: root)
    #expect(await reopened.remoteVoices() == [reference])
    #expect(reference.contactID == contact.id && reference.remoteID == "remote-test")
}

@Test func aFailedLocalVoiceMappingCleansUpTheRemoteRegistration() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let path = root.appendingPathComponent("speakers.json")
    try FileManager.default.removeItem(at: path)
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
    let service = StubRemoteVoiceService(failDelete: false)
    do {
        _ = try await directory.enrollRemoteVoice(contactID: contact.id, samples: [0.2], groupID: "meeting_scribe", using: service)
        Issue.record("本地保存失败不能显示成功")
    } catch {}
    #expect(await service.deleted == ["remote-test"])
    #expect(await directory.remoteVoices().isEmpty)
}

@Test func aFailedVoiceCleanupReportsTheRemoteIDForRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let path = root.appendingPathComponent("speakers.json")
    try FileManager.default.removeItem(at: path)
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
    let service = StubRemoteVoiceService(failDelete: true)
    await #expect(throws: RemoteVoiceEnrollmentError.cleanupRequired(providerAccount: "account-a", remoteID: "remote-test")) {
        _ = try await directory.enrollRemoteVoice(contactID: contact.id, samples: [0.2], groupID: "meeting_scribe", using: service)
    }
    #expect(await directory.remoteVoices().isEmpty)
}

private actor StubRemoteVoiceService: RemoteVoiceEnrolling {
    let providerAccount = "account-a"
    let failDelete: Bool
    private(set) var deleted: [String] = []
    init(failDelete: Bool) { self.failDelete = failDelete }
    func enroll(samples: [Float], groupID: String, nickname: String) async throws -> String { "remote-test" }
    func delete(voiceprintID: String) async throws {
        if failDelete { throw URLError(.cannotConnectToHost) }
        deleted.append(voiceprintID)
    }
}

@Test func aRemoteVoiceRemainsRecordedWhenItsRemoteDeletionFails() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let voice = try await directory.rememberRemoteVoice(contactID: contact.id, providerAccount: "account-a", remoteID: "voice-123", groupID: "meeting_scribe")
    let failing = StubRemoteVoiceDeleter(shouldFail: true)
    await #expect(throws: URLError.self) { try await directory.forgetRemoteVoice(voice.id, using: failing) }
    let reopened = try SpeakerDirectory(directory: root)
    #expect(await reopened.remoteVoices().map(\.remoteID) == ["voice-123"])
    let succeeding = StubRemoteVoiceDeleter(shouldFail: false)
    try await reopened.forgetRemoteVoice(voice.id, using: succeeding)
    #expect(await reopened.remoteVoices().isEmpty)
    #expect(await succeeding.deleted == ["voice-123"])
}

@Test func interruptedDeletionIsRecoverableAfterRestartAndCannotSuggestTheVoice() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let voice = try await directory.rememberRemoteVoice(contactID: contact.id, providerAccount: "account-a", remoteID: "voice-123", groupID: "meeting_scribe")
    await #expect(throws: URLError.self) { try await directory.forgetRemoteVoice(voice.id, using: StubRemoteVoiceDeleter(shouldFail: true)) }
    let reopened = try SpeakerDirectory(directory: root)
    #expect(await reopened.remoteVoices().first?.deletionPending == true)
    let matcher = StubRemoteMatcher(matches: [RemoteVoiceMatch(voiceprintID: "voice-123", score: 99)])
    #expect(try await reopened.remoteVoiceCandidates(samples: [0.2], groupID: "meeting_scribe", using: matcher).isEmpty)
    #expect(await matcher.calls == 0)
    try await reopened.forgetRemoteVoice(voice.id, using: StubRemoteVoiceDeleter(shouldFail: false))
    #expect(await reopened.remoteVoices().isEmpty)
}

@Test func confirmedCloudDeletionCanClearOnlyAPendingLocalReference() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let voice = try await directory.rememberRemoteVoice(contactID: contact.id, providerAccount: "account-a", remoteID: "voice-123", groupID: "meeting_scribe")
    await #expect(throws: WorkspaceError.invalidTransition) { try await directory.clearConfirmedDeletedRemoteVoice(voice.id) }
    await #expect(throws: URLError.self) { try await directory.forgetRemoteVoice(voice.id, using: StubRemoteVoiceDeleter(shouldFail: true)) }
    try await directory.clearConfirmedDeletedRemoteVoice(voice.id)
    let reopened = try SpeakerDirectory(directory: root)
    #expect(await reopened.remoteVoices().isEmpty)
}

private actor StubRemoteVoiceDeleter: RemoteVoiceDeleting {
    let shouldFail: Bool
    let providerAccount = "account-a"
    private(set) var deleted: [String] = []
    init(shouldFail: Bool) { self.shouldFail = shouldFail }
    func delete(voiceprintID: String) async throws {
        if shouldFail { throw URLError(.cannotConnectToHost) }
        deleted.append(voiceprintID)
    }
}

@Test func aRemoteVoiceCannotBeDeletedThroughAnotherProviderAccount() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    let voice = try await directory.rememberRemoteVoice(contactID: contact.id, providerAccount: "account-b", remoteID: "voice-123", groupID: "meeting_scribe")
    let service = StubRemoteVoiceDeleter(shouldFail: false)
    await #expect(throws: WorkspaceError.invalidTransition) { try await directory.forgetRemoteVoice(voice.id, using: service) }
    #expect(await service.deleted.isEmpty)
    #expect(await directory.remoteVoices().count == 1)
}

@Test func unknownSpeakersCannotBeLinkedAsOnePersonWithoutExplicitSelection() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    var meeting = MeetingRecord(title: "未区分的发言", mode: .inPerson)
    meeting.utterances = [
        Utterance(text: "第一段", start: 0, end: 2, source: .microphone, speaker: .unknown),
        Utterance(text: "可能是另一人", start: 2, end: 4, source: .microphone, speaker: .unknown)
    ]
    await #expect(throws: SpeakerAssociationError.unidentifiedGroup) {
        try await directory.associate(meeting, utteranceID: meeting.utterances[0].id, contactID: contact.id, scope: .meetingSpeaker)
    }
    #expect(await directory.resolve(meeting).utterances.map(\.speaker.id) == ["unknown", "unknown"])
    let selected = try await directory.associate(meeting, utteranceID: meeting.utterances[0].id, contactID: contact.id, scope: .utterance)
    #expect(selected.record.utterances.map(\.speaker.name) == ["陈宇", "未知"])
}

@Test func onlineRemoteChannelIsNotAssumedToBeASinglePerson() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try SpeakerDirectory(directory: root)
    let contact = try await directory.createContact(name: "陈宇")
    var meeting = MeetingRecord(title: "多人远端", mode: .online)
    meeting.utterances = [Utterance(text: "对方一", start: 0, end: 2, source: .system, speaker: .remote),
                          Utterance(text: "对方二", start: 2, end: 4, source: .system, speaker: .remote)]
    await #expect(throws: SpeakerAssociationError.unidentifiedGroup) {
        try await directory.associate(meeting, utteranceID: meeting.utterances[0].id, contactID: contact.id, scope: .meetingSpeaker)
    }
    #expect(await directory.resolve(meeting).utterances.map(\.speaker.id) == ["remote", "remote"])
}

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
