import Foundation
import AVFoundation
import Testing
import MeetingScribeCore

@Test func revisedSpeechAudioDoesNotOverwriteAnEarlierPlayableRevision() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let meeting = MeetingRecord(title: "修订回听", mode: .online)
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 16_000), source: .microphone, at: 0, to: meeting.id)
    try await archive.appendAudio([Float](repeating: 0.2, count: 16_000), source: .microphone, at: 1, to: meeting.id)
    let original = Utterance(text: "原始片段", start: 0, end: 1, source: .microphone, speaker: .you)
    let revised = Utterance(id: original.id, text: "修订片段", start: 0, end: 2, source: .microphone, speaker: .you)
    let originalURL = try await archive.playableClip(for: original, in: meeting.id)
    let revisedURL = try await archive.playableClip(for: revised, in: meeting.id)
    #expect(originalURL != revisedURL)
    #expect(try AVAudioFile(forReading: originalURL).length == 16_000)
    #expect(try AVAudioFile(forReading: revisedURL).length == 32_000)
}

@Test func aSavedMeetingCanBeRecoveredByANewArchiveInstance() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var workspace = MeetingWorkspace(title: "可恢复的周会", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    try workspace.append(Utterance(text: "周五验收", start: 0, end: 2, source: .system, speaker: .remote))
    let archive = try MeetingArchive(directory: directory)
    try await archive.save(workspace.record)

    let reopened = try MeetingArchive(directory: directory)
    let restored = try await reopened.load(workspace.record.id)
    #expect(restored.title == "可恢复的周会")
    #expect(restored.utterances.map(\.text) == ["周五验收"])
    #expect(restored.startedAt == Date(timeIntervalSince1970: 1_000))
}

@Test func utteranceAudioIsRecoveredFromTheCorrectSourceAndTimeRange() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let record = MeetingRecord(title: "分段回听", mode: .online)
    try await archive.save(record)
    try await archive.appendAudio([Float](repeating: 0.1, count: 16_000), source: .microphone, at: 0, to: record.id)
    try await archive.appendAudio([Float](repeating: 0.7, count: 16_000), source: .microphone, at: 1, to: record.id)
    try await archive.appendAudio([Float](repeating: 0.2, count: 32_000), source: .system, at: 0, to: record.id)
    let utterance = Utterance(text: "只听这一段", start: 1, end: 2, source: .microphone, speaker: .you)

    let reopened = try MeetingArchive(directory: directory)
    let samples = try await reopened.audioSamples(for: utterance, in: record.id)
    #expect(samples.count == 16_000)
    #expect(samples.first == 0.7)
    #expect(samples.last == 0.7)
}

@Test func aSpeechSnippetProducesAnAudioFileTheMacPlayerCanRead() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let record = MeetingRecord(title: "可播放片段", mode: .online)
    try await archive.save(record)
    try await archive.appendAudio([Float](repeating: 0.25, count: 16_000), source: .microphone, at: 0, to: record.id)
    let utterance = Utterance(text: "测试片段", start: 0, end: 1, source: .microphone, speaker: .you)
    let url = try await archive.playableClip(for: utterance, in: record.id)
    let file = try AVAudioFile(forReading: url)
    #expect(file.length == 16_000)
    #expect(file.fileFormat.sampleRate == 16_000)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000))
    try file.read(into: buffer)
    #expect(buffer.floatChannelData?[0][0] == 0.25)
}

@Test func waveformPeaksComeFromTheSelectedSpeechAudio() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let record = MeetingRecord(title: "真实波形", mode: .online)
    try await archive.save(record)
    let samples: [Float] = [0, 0.5, -1, 0.25].flatMap { [Float](repeating: $0, count: 4_000) }
    try await archive.appendAudio(samples, source: .microphone, at: 0, to: record.id)
    let utterance = Utterance(text: "波形片段", start: 0, end: 1, source: .microphone, speaker: .you)
    let peaks = try await archive.waveform(for: utterance, in: record.id, bars: 4)
    #expect(peaks == [0, 0.5, 1, 0.25])
}

@Test func savedMeetingsCanBeFoundByTitleWithNewestFirst() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    for (title, time) in [("产品周会", 1_000.0), ("研发周会", 2_000.0), ("客户沟通", 3_000.0)] {
        var workspace = MeetingWorkspace(title: title, mode: .online)
        try workspace.start(at: Date(timeIntervalSince1970: time))
        try await archive.save(workspace.record)
    }
    let result = try await archive.list(query: "周会")
    #expect(result.records.map(\.title) == ["研发周会", "产品周会"])
}

@Test func interruptedMeetingRecoveryPreservesUntranscribedAudio() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    var workspace = MeetingWorkspace(title: "意外退出", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    try workspace.append(Utterance(text: "已转录的一句", start: 0, end: 1, source: .microphone, speaker: .you))
    try await archive.save(workspace.record)
    try await archive.appendAudio([Float](repeating: 0.3, count: 48_000), source: .microphone, at: 0, to: workspace.record.id)
    let reopened = try MeetingArchive(directory: directory)
    let recovered = try await reopened.recover(workspace.record.id)
    #expect(recovered.phase == .review)
    #expect(recovered.endedAt == Date(timeIntervalSince1970: 1_003))
    #expect(recovered.utterances.map(\.text) == ["已转录的一句"])
    #expect(recovered.failureMessage?.contains("恢复") == true)
    let tail = Utterance(text: "尚未转录的录音", start: 1, end: 3, source: .microphone, speaker: .you)
    #expect(try await reopened.audioSamples(for: tail, in: recovered.id).count == 32_000)
}

@Test func reviewedMeetingCanBeArchivedIntoAProject() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    var workspace = MeetingWorkspace(title: "归档", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    try workspace.requestStop(at: Date(timeIntervalSince1970: 1_010))
    try workspace.complete()
    try await archive.save(workspace.record)
    let project = UUID()
    let final = try await archive.finalize(workspace.record.id, projectID: project)
    let restored = try await archive.load(final.id)
    #expect(restored.phase == .archived)
    #expect(restored.projectID == project)
}

@Test func recoveryShowsTheUntranscribedTailOfEachSourceAsAPlayableSavedIssue() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    var workspace = MeetingWorkspace(title: "处理中退出", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    try workspace.append(Utterance(text: "已完成的文字", start: 0, end: 1, source: .microphone, speaker: .you))
    try await archive.save(workspace.record)
    try await archive.appendAudio([Float](repeating: 0.3, count: 48_000), source: .microphone, at: 0, to: workspace.record.id)
    try await archive.appendAudio([Float](repeating: 0.6, count: 32_000), source: .system, at: 0, to: workspace.record.id)
    _ = try await archive.recover(workspace.record.id)
    let reopened = try MeetingArchive(directory: directory)
    let recovered = try await reopened.recover(workspace.record.id)
    let issues = try #require(recovered.processingIssues)
    #expect(issues.count == 2)
    let microphone = try #require(issues.first { $0.source == .microphone })
    let system = try #require(issues.first { $0.source == .system })
    #expect(microphone.kind == .transcription)
    #expect(microphone.start == 1 && microphone.end == 3)
    #expect(system.start == 0 && system.end == 2)
    #expect(microphone.message.contains("回听"))
    let tail = Utterance(id: microphone.id, text: microphone.message, start: microphone.start, end: microphone.end, source: microphone.source, speaker: .you)
    let file = try AVAudioFile(forReading: await reopened.playableClip(for: tail, in: recovered.id))
    #expect(file.length == 32_000)
    #expect(recovered.utterances.map(\.text) == ["已完成的文字"])
}

@Test func interruptedOnlineSpeakerStreamKeepsEarlierUnconfirmedAudioReviewable() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let settings = MeetingRecordingSettings(transcriptionModel: "16k_zh_en_speaker_2.0", systemAudioEnabled: true, transcriptionProvider: "tencent")
    var workspace = MeetingWorkspace(title: "流式处理中退出", mode: .online, recordingSettings: settings)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    let confirmed = Utterance(text: "已经确认的发言", start: 1, end: 2, source: .system, speaker: .remote)
    try workspace.append(confirmed)
    try await archive.save(workspace.record)
    try await archive.appendAudio([Float](repeating: 0.3, count: 48_000), source: .system, at: 0, to: workspace.record.id)
    let recovered = try await archive.recover(workspace.record.id)
    let issue = try #require(recovered.processingIssues?.first { $0.source == .system })
    #expect(issue.start == 0 && issue.end == 3)
    #expect(recovered.utterances == [confirmed])
    let clip = Utterance(text: "原音", start: issue.start, end: issue.end, source: .system, speaker: .remote)
    #expect(try await archive.audioSamples(for: clip, in: recovered.id).count == 48_000)
    let retried = try await archive.retryTranscription(issueID: issue.id, in: recovered.id, recognizer: RecoveryFixtureRecognizer())
    #expect(retried.utterances.map(\.text) == ["补回的发言", "已经确认的发言", "补回的发言"])
    #expect(retried.utterances.map(\.start) == [0, 1, 2])
    #expect(retried.utterances[1].id == confirmed.id)
    #expect(retried.processingIssues?.isEmpty == true)
}

private struct RecoveryFixtureRecognizer: SpeechRecognizing {
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        [RecognizedSpeech(text: "补回的发言", start: 0, end: Double(samples.count) / 16_000)]
    }
}

@Test func aLateWorkspaceSaveCannotUndoArchivingOrAudioCleanup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var workspace = MeetingWorkspace(title: "迟到保存", mode: .online)
    try workspace.start(at: Date())
    try workspace.requestStop(at: Date())
    try workspace.complete()
    let earlier = workspace.record
    try await archive.save(earlier)
    let project = UUID()
    let archived = try await archive.finalize(earlier.id, projectID: project)
    let cleanedAt = Date()
    try await archive.removeAudio(earlier.id, at: cleanedAt)
    // Another archive instance represents a delayed writer, not a mocked store.
    try await MeetingArchive(directory: root).save(archived)
    try await archive.save(earlier)
    let reopened = try await MeetingArchive(directory: root).load(earlier.id)
    #expect(reopened.phase == .archived)
    #expect(reopened.projectID == project)
    #expect(reopened.audioRemovedAt == cleanedAt)
}

@Test func anUnreadableArchiveDoesNotHideOtherMeetings() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    let valid = MeetingRecord(title: "仍能读取的会议", mode: .online)
    try await archive.save(valid)
    // Simulate an external incomplete/legacy JSON file in the public storage folder.
    let unreadable = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
    try Data("{}".utf8).write(to: unreadable)
    let result = try await archive.list()
    #expect(result.records.map(\.title) == ["仍能读取的会议"])
    #expect(result.unreadableCount == 1)
}

@Test func audioRetentionIsOptInAndOnlyCleansExpiredArchivedAudio() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var archived = MeetingRecord(title: "旧会议", mode: .online)
    archived.phase = .archived
    archived.endedAt = Date(timeIntervalSince1970: 1_000)
    let speech = Utterance(text: "纪要仍保留", start: 0, end: 1, source: .microphone, speaker: .you)
    archived.utterances = [speech]
    var active = MeetingRecord(title: "进行中", mode: .online)
    active.phase = .recording
    active.endedAt = Date(timeIntervalSince1970: 1_000)
    for record in [archived, active] {
        try await archive.save(record)
        try await archive.appendAudio([Float](repeating: 0.2, count: 16_000), source: .microphone, at: 0, to: record.id)
    }
    let now = Date(timeIntervalSince1970: 1_000 + 40 * 86_400)
    #expect(try await archive.retentionPolicy() == .keepForever)
    #expect(try await archive.cleanExpiredAudio(at: now).isEmpty)
    try await archive.setRetentionPolicy(.days(30))
    #expect(try await archive.cleanExpiredAudio(at: now) == [archived.id])
    #expect(try await archive.load(archived.id).utterances.first?.text == "纪要仍保留")
    #expect(try await archive.load(archived.id).audioRemovedAt == now)
    do { _ = try await archive.audioSamples(for: speech, in: archived.id); Issue.record("清理后的录音仍然可用") } catch {}
    #expect(try await archive.audioSamples(for: speech, in: active.id).count == 16_000)
}

@Test func deletingOneMeetingIsRecoverableAndLeavesOtherMeetingsUntouched() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var first = MeetingRecord(title: "移入回收站", mode: .online)
    first.phase = .review
    let second = MeetingRecord(title: "保留", mode: .online)
    try await archive.save(first)
    try await archive.save(second)
    try await archive.appendAudio([Float](repeating: 0.4, count: 16_000), source: .microphone, at: 0, to: first.id)
    try await archive.moveToTrash(first.id)
    #expect(try await archive.list().records.map(\.id) == [second.id])
    #expect(try await archive.trashedMeetings().map(\.id) == [first.id])
    try await archive.restoreFromTrash(first.id)
    #expect(try await archive.load(first.id).title == "移入回收站")
    let speech = Utterance(text: "恢复的原音", start: 0, end: 1, source: .microphone, speaker: .you)
    #expect(try await archive.audioSamples(for: speech, in: first.id).first == 0.4)
    #expect(try await archive.load(second.id).title == "保留")
}

@Test func permanentlyDeletingATrashedMeetingRemovesItsAssetsAndLeavesOtherMeetingsUntouched() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var deleted = MeetingRecord(title: "彻底删除", mode: .online)
    deleted.phase = .review
    let retained = MeetingRecord(title: "仍然保留", mode: .online)
    try await archive.save(deleted)
    try await archive.save(retained)
    try await archive.saveAssistant(AssistantState(), for: deleted.id)
    try await archive.appendAudio([Float](repeating: 0.3, count: 16_000), source: .microphone, at: 0, to: deleted.id)
    try await archive.moveToTrash(deleted.id)

    try await archive.permanentlyDeleteFromTrash(deleted.id)

    #expect(try await archive.trashedMeetings().isEmpty)
    #expect(try await archive.list().records.map(\.id) == [retained.id])
    do {
        _ = try await archive.load(deleted.id)
        Issue.record("彻底删除后仍能读取会议")
    } catch {
        // Expected: the record and its assets were removed from the archive.
    }
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("trash/\(deleted.id.uuidString)").path))
    #expect(try await archive.load(retained.id).title == "仍然保留")
}

@Test func aLateAssistantWriteCannotRecreateATrashedMeeting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var record = MeetingRecord(title: "迟到助手写入", mode: .online)
    record.phase = .review
    try await archive.save(record)
    try await archive.saveAssistant(AssistantState(), for: record.id)
    try await archive.moveToTrash(record.id)

    var late = AssistantState()
    late.revision = 1
    do {
        try await archive.saveAssistant(late, for: record.id)
        Issue.record("会议移入回收站后仍接受迟到的助手写入")
    } catch {
        // Expected: the canonical record is no longer in the active archive.
    }

    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("assistant/\(record.id.uuidString).json").path))
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("trash/\(record.id.uuidString)/assistant.json").path))
}

@Test func anUnreadableTrashEntryDoesNotHideOtherRecoverableMeetings() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var readable = MeetingRecord(title: "可恢复会议", mode: .online)
    readable.phase = .archived
    try await archive.save(readable)
    try await archive.moveToTrash(readable.id)

    let broken = root.appendingPathComponent("trash/损坏目录")
    try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
    try Data("不是有效会议记录".utf8).write(to: broken.appendingPathComponent("record.json"))

    let listing = try await archive.listTrash()
    #expect(listing.records.map(\.id) == [readable.id])
    #expect(listing.unreadableCount == 1)
    #expect(try await archive.trashedMeetings().map(\.id) == [readable.id])
}

@Test func historySearchFindsSpokenContentWithinTheChosenDates() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    for time in [1_000.0, 2_000.0] {
        var record = MeetingRecord(title: "周会", mode: .online)
        record.startedAt = Date(timeIntervalSince1970: time)
        record.utterances = [Utterance(text: "周五验收、周一上线", start: 0, end: 1, source: .system, speaker: .remote)]
        try await archive.save(record)
    }
    let found = try await archive.list(query: "周一上线", since: Date(timeIntervalSince1970: 1_500), until: Date(timeIntervalSince1970: 2_500))
    #expect(found.records.count == 1)
    #expect(found.records.first?.startedAt == Date(timeIntervalSince1970: 2_000))
}

@Test func historySearchFindsManualAssistantQuestionsAndAnswers() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var record = MeetingRecord(title: "会中问答", mode: .online)
    record.startedAt = Date(timeIntervalSince1970: 4_000)
    try await archive.save(record)

    let exchangeID = UUID()
    let stateJSON: [String: Any] = [
        "conversation": [[
            "id": exchangeID.uuidString,
            "question": "客户验收需要哪些前提？",
            "text": "需要测试通过和客户书面确认。",
            "status": "ready",
            "utteranceIDs": []
        ]]
    ]
    let state = try JSONDecoder().decode(AssistantState.self, from: JSONSerialization.data(withJSONObject: stateJSON))
    try await archive.saveAssistant(state, for: record.id)

    let foundByQuestion = try await archive.list(query: "客户验收")
    #expect(foundByQuestion.records.map(\.id) == [record.id])
    let foundByAnswer = try await archive.list(query: "书面确认")
    #expect(foundByAnswer.records.map(\.id) == [record.id])
}

@Test func anEarlierAssistantDraftLoadsWithoutLosingItsUserRevision() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    let record = MeetingRecord(title: "旧草稿兼容", mode: .online)
    try await archive.save(record)
    let noteID = UUID()
    // External on-disk input produced by the first assistant-draft format.
    let original: [String: Any] = ["notes": [["id": noteID.uuidString, "kind": "decision", "text": "人工修订仍在", "utteranceIDs": [UUID().uuidString], "isUserEdited": true, "revisions": ["原始文字"]]]]
    let folder = root.appendingPathComponent("assistant")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: original).write(to: folder.appendingPathComponent(record.id.uuidString).appendingPathExtension("json"))
    let restored = try await archive.loadAssistant(for: record.id)
    #expect(restored.notes.first?.id == noteID)
    #expect(restored.notes.first?.text == "人工修订仍在")
    #expect(restored.notes.first?.isUserEdited == true)
    #expect(restored.notes.first?.revisions == ["原始文字"])
    #expect(restored.preferences.minutesEnabled)
    #expect(restored.knowledgeScope.documentIDs.isEmpty)
}

@Test func reopeningAProjectMeetingPreservesItsDocumentOnlyReferenceScope() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = try MeetingArchive(directory: root)
    var record = MeetingRecord(title: "归档归属与引用独立", mode: .online)
    record.projectID = UUID()
    record.phase = .archived
    try await archive.save(record)
    let document = UUID()
    var assistant = AssistantState()
    assistant.knowledgeScope = KnowledgeScope(documentIDs: [document])
    try await archive.saveAssistant(assistant, for: record.id)
    let restored = try await archive.open(record.id)
    #expect(restored.record.projectID == record.projectID)
    #expect(restored.assistant.knowledgeScope.documentIDs == [document])
    #expect(restored.assistant.knowledgeScope.projectIDs.isEmpty)
}

@Test func archiveCacheReturnsFreshRecordsAndAssistantStatesAfterUpdates() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = try MeetingArchive(directory: directory)
    var record = MeetingRecord(title: "缓存一致性", mode: .online, background: "旧背景", goals: "旧目标")
    try await archive.save(record)
    #expect(try await archive.load(record.id).title == "缓存一致性")
    record.title = "缓存一致性（修订）"
    record.background = "新背景"
    record.goals = "新目标"
    try await archive.save(record)
    let reloaded = try await archive.load(record.id)
    #expect(reloaded.title == "缓存一致性（修订）")
    #expect(reloaded.background == "新背景" && reloaded.goals == "新目标")

    func assistantState(revision: Int, noteTexts: [String]) throws -> AssistantState {
        let json: [String: Any] = [
            "revision": revision,
            "notes": noteTexts.map { ["id": UUID().uuidString, "kind": "topic", "text": $0, "utteranceIDs": []] }
        ]
        return try JSONDecoder().decode(AssistantState.self, from: JSONSerialization.data(withJSONObject: json))
    }
    try await archive.saveAssistant(try assistantState(revision: 1, noteTexts: ["第一版"]), for: record.id)
    #expect(try await archive.loadAssistant(for: record.id).notes.first?.text == "第一版")
    try await archive.saveAssistant(try assistantState(revision: 2, noteTexts: ["第一版", "第二版"]), for: record.id)
    let latest = try await archive.loadAssistant(for: record.id)
    #expect(latest.revision == 2 && latest.notes.count == 2)

    let listing = try await archive.list(query: "修订")
    #expect(listing.records.map(\.id) == [record.id])
}
