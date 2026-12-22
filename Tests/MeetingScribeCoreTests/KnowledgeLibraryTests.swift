import Foundation
import CoreGraphics
import CoreText
import Testing
import MeetingScribeCore

@Test func anOlderLongPassageCanBeSearchedInSmallPiecesWithoutChangingItsExistingCitation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let documentID = UUID(), originalID = UUID()
    let original = String(repeating: "历史说明：这是背景资料。", count: 1_000) + "蓝鲸结算编号为七八九。"
    let catalog: [[String: Any]] = [["id": documentID.uuidString, "title": "旧版长段资料", "status": "ready", "version": 1,
        "passages": [["id": originalID.uuidString, "documentID": documentID.uuidString, "version": 1,
            "title": "旧版长段资料", "text": original, "paragraph": 7, "page": 3]]]]
    try JSONSerialization.data(withJSONObject: catalog).write(to: root.appendingPathComponent("catalog.json"))
    let library = try KnowledgeLibrary(directory: root)
    let results = try await library.search("蓝鲸结算编号", scope: KnowledgeScope(documentIDs: [documentID]), limit: 1)
    let found = try #require(results.first)
    #expect(found.text.count <= 1_200)
    #expect(found.text.contains("蓝鲸结算编号为七八九"))
    #expect(found.paragraph == 7 && found.page == 3 && found.version == 1)
    #expect(await library.resolve(originalID).status == .current)
    #expect(await library.resolve(originalID).passage?.text == original)
    let reopened = try KnowledgeLibrary(directory: root)
    #expect(try await reopened.search("蓝鲸结算编号", scope: KnowledgeScope(documentIDs: [documentID]), limit: 1).map(\.id) == results.map(\.id))
    #expect(await reopened.resolve(found.id).passage == found)
}

@Test func aLongUnbrokenParagraphIsRetrievedAsBoundedOriginalEvidenceIncludingItsEnd() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let original = "开篇：红杉设备用于验收。" + String(repeating: "这是背景资料，记录例行讨论的说明。", count: 800)
        + "末尾补充：蓝鲸结算编号为七八九，必须取得客户书面确认。"
    let file = root.appendingPathComponent("长段落.txt")
    try original.write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(file)
    #expect(document.status == .ready)
    #expect(document.passages.allSatisfy { $0.text.count <= 1_200 })
    let reopened = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let tail = try #require(try await reopened.search("蓝鲸结算编号", scope: KnowledgeScope(documentIDs: [document.id]), limit: 1).first)
    #expect(tail.text.contains("蓝鲸结算编号为七八九"))
    #expect(original.contains(tail.text))
    #expect(tail.paragraph == 1 && tail.version == 1)
    #expect(await reopened.resolve(tail.id).passage == tail)
    let head = try #require(try await reopened.search("红杉设备", scope: KnowledgeScope(documentIDs: [document.id]), limit: 1).first)
    #expect(head.text.contains("红杉设备用于验收"))
}

@Test func importedKnowledgeCanBeSearchedOnlyWithinTheSelectedScopeAfterRestart() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let selected = root.appendingPathComponent("交付计划.md")
    let other = root.appendingPathComponent("未选资料.txt")
    try "# 交付安排\n\n周五验收、周一上线。".write(to: selected, atomically: true, encoding: .utf8)
    try "交付安排：明天上线。".write(to: other, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let imported = try await library.importFile(selected)
    _ = try await library.importFile(other)
    let reopened = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let hits = try await reopened.search("交付安排", scope: KnowledgeScope(documentIDs: [imported.id]))
    #expect(imported.status == .ready)
    #expect(!hits.isEmpty)
    #expect(hits.allSatisfy { $0.documentID == imported.id })
    #expect(hits.contains { $0.text.contains("周五验收") })
    #expect(try await reopened.search("交付", scope: KnowledgeScope()).isEmpty)
}

@Test func aConflictQuestionRetrievesEvidenceFromEverySelectedDocument() async throws {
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
    let hits = try await library.search("两份验收条款对于客户书面确认的要求是否一致？现在应按哪份执行？", scope: KnowledgeScope(documentIDs: [first.id, second.id]))
    #expect(Set(hits.map(\.documentID)) == Set([first.id, second.id]))
}

@Test func aTextPDFKeepsThePageNumberForItsEvidence() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("Release.pdf")
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    context.beginPDFPage(nil)
    context.textPosition = CGPoint(x: 50, y: 700)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Release Monday after acceptance Friday.", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 14, nil)]))
    CTLineDraw(line, context)
    context.endPDFPage()
    context.closePDF()
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let document = try await library.importFile(url)
    #expect(document.status == .ready)
    let hits = try await library.search("Release", scope: KnowledgeScope(documentIDs: [document.id]))
    #expect(hits.first?.page == 1)
    #expect(hits.first?.text.contains("Monday") == true)
}

@Test func updatingOrRemovingKnowledgeNeverRedirectsAnExistingCitation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("计划.txt")
    try "交付计划：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let original = try await library.importFile(file)
    let hit = try #require(try await library.search("交付", scope: KnowledgeScope(documentIDs: [original.id])).first)
    try "交付计划：周二上线".write(to: file, atomically: true, encoding: .utf8)
    let updated = try await library.importFile(file, replacing: original.id)
    #expect(updated.id == original.id)
    #expect(updated.version == 2)
    let previous = await library.resolve(hit.id)
    #expect(previous.status == .superseded)
    #expect(previous.passage?.text == "交付计划：周一上线")
    let current = try await library.search("交付", scope: KnowledgeScope(documentIDs: [original.id]))
    #expect(current.map(\.text) == ["交付计划：周二上线"])
    try await library.remove(original.id)
    let reopened = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    #expect(await reopened.resolve(hit.id).status == .removed)
    #expect(try await reopened.search("交付", scope: KnowledgeScope(documentIDs: [original.id])).isEmpty)
}

@Test func aFailedImportIsVisibleAndCanBeRetriedWithoutBeingSearchableEarly() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("重试.txt")
    try "".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let failed = try await library.importFile(file)
    #expect(failed.status == .failed)
    #expect(failed.issue?.contains("文本") == true)
    #expect(await library.list().count == 1)
    #expect(try await library.search("验收", scope: KnowledgeScope(documentIDs: [failed.id])).isEmpty)
    try "周五验收".write(to: file, atomically: true, encoding: .utf8)
    let retried = try await library.retryImport(failed.id, from: file)
    #expect(retried.id == failed.id)
    #expect(retried.status == .ready)
    #expect(retried.issue == nil)
    #expect(try await library.search("验收", scope: KnowledgeScope(documentIDs: [failed.id])).count == 1)
}

@Test func projectSelectionSearchesOnlyDocumentsAssignedToThatProject() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付计划：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let project = try await library.createProject(name: "产品发布")
    let selected = try await library.importFile(file)
    _ = try await library.importFile(file)
    try await library.assignDocument(selected.id, to: project.id)
    let reopened = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    #expect(await reopened.projects().map(\.name) == ["产品发布"])
    let hits = try await reopened.search("交付", scope: KnowledgeScope(projectIDs: [project.id]))
    #expect(hits.map(\.documentID) == [selected.id])
}

@Test func addingMeetingMinutesToKnowledgeRequiresExplicitlyConfirmedNotes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try KnowledgeLibrary(directory: root)
    var meeting = MeetingRecord(title: "发布评审", mode: .online)
    let speech = Utterance(text: "周五验收，发布时间未定", start: 0, end: 2, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let assistant = MeetingAssistant(model: ConfirmedMinutesModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .decision, text: "周五验收", utteranceIDs: [speech.id]),
        NoteProposal(kind: .openQuestion, text: "发布时间未定", utteranceIDs: [speech.id])
    ])))
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(id)
    let imported = try await library.importConfirmedMinutes(meeting: meeting, assistant: await assistant.snapshot())
    let text = imported.passages.map(\.text).joined(separator: "\n")
    #expect(text.contains("周五验收"))
    #expect(!text.contains("发布时间未定"))
    #expect(imported.sourceMeetingID == meeting.id)
}

private struct ConfirmedMinutesModel: AssistantGenerating {
    let output: AssistantOutput
    func generate(_ context: AssistantContext) async throws -> AssistantOutput { output }
}

@Test func aLongConfirmedMinuteIsSearchableAsBoundedEvidenceImmediatelyAfterCollection() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try KnowledgeLibrary(directory: root)
    var meeting = MeetingRecord(title: "收录长纪要", mode: .online)
    let speech = Utterance(text: "我们确认保留详细验收说明，最后的蓝鲸结算编号为七八九。", start: 0, end: 3, source: .system, speaker: .remote)
    meeting.utterances = [speech]
    let text = String(repeating: "已确认的验收说明及核对步骤。", count: 300) + "蓝鲸结算编号为七八九。"
    let assistant = MeetingAssistant(model: ConfirmedMinutesModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .decision, text: text, utteranceIDs: [speech.id])
    ])))
    await assistant.observe(meeting)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(id)
    let document = try await library.importConfirmedMinutes(meeting: meeting, assistant: await assistant.snapshot())
    let passage = try #require(try await library.search("蓝鲸结算编号", scope: KnowledgeScope(documentIDs: [document.id]), limit: 1).first)
    #expect(passage.text.count <= 1_200)
    #expect(passage.text.contains("蓝鲸结算编号为七八九"))
    #expect(text.contains(passage.text))
    #expect(document.sourceMeetingID == meeting.id)
    #expect(await library.resolve(passage.id).status == .current)
}

@Test func aConfirmedMinuteWhoseSourceChangedCannotEnterKnowledgeAsCurrent() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try KnowledgeLibrary(directory: root)
    var workspace = MeetingWorkspace(title: "变更原话后收录", mode: .online)
    try workspace.start(at: Date())
    let original = Utterance(text: "周五上线", start: 0, end: 2, source: .system, speaker: .remote)
    try workspace.append(original)
    let assistant = MeetingAssistant(model: ConfirmedMinutesModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .decision, text: "周五上线", utteranceIDs: [original.id])
    ])))
    await assistant.observe(workspace.record)
    let id = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(id)
    let priorState = await assistant.snapshot()
    try workspace.append(Utterance(id: original.id, text: "周五验收，上线时间未定", start: 0, end: 3, source: .system, speaker: .remote))
    do {
        _ = try await library.importConfirmedMinutes(meeting: workspace.record, assistant: priorState)
        Issue.record("来源已经变更，旧确认不能直接收录")
    } catch WorkspaceError.invalidTransition {}
    #expect(await library.list().isEmpty)
}

@Test func aFailedKnowledgeRemovalLeavesTheSavedDocumentSearchable() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let folder = root.appendingPathComponent("library")
    let library = try KnowledgeLibrary(directory: folder)
    let document = try await library.importFile(file)
    try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("backup"))
    try Data("目录暂不可写".utf8).write(to: folder)
    do { try await library.remove(document.id); Issue.record("保存失败应报告") } catch {}
    #expect(await library.list().map(\.id) == [document.id])
    #expect(try await library.search("交付安排", scope: KnowledgeScope(documentIDs: [document.id])).map(\.text) == ["交付安排：周一上线"])
}

@Test func aKnowledgeImportThatCannotSaveItsInitialStateDoesNotAppearAsProcessing() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: file, atomically: true, encoding: .utf8)
    let folder = root.appendingPathComponent("library")
    let library = try KnowledgeLibrary(directory: folder)
    try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("backup"))
    try Data("目录暂不可写".utf8).write(to: folder)
    do { _ = try await library.importFile(file); Issue.record("保存失败应报告") } catch {}
    #expect(await library.list().isEmpty)
}

@Test func anInterruptedKnowledgeImportBecomesRetryableAfterRestart() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let id = UUID()
    // Persisted checkpoint left by a process exiting during import; reopened only through the library API.
    let checkpoint = """
    [{"id":"\(id.uuidString)","title":"交付计划","status":"processing","version":1,"passages":[]}]
    """
    try Data(checkpoint.utf8).write(to: root.appendingPathComponent("catalog.json"))
    let library = try KnowledgeLibrary(directory: root)
    let interrupted = try #require(await library.list().first)
    #expect(interrupted.status == .failed)
    #expect(interrupted.issue?.contains("未完成") == true)
    #expect(try await library.search("交付", scope: KnowledgeScope(documentIDs: [id])).isEmpty)
    let source = root.appendingPathComponent("交付.txt")
    try "交付安排：周一上线".write(to: source, atomically: true, encoding: .utf8)
    let retried = try await library.retryImport(id, from: source)
    #expect(retried.id == id)
    #expect(retried.status == .ready)
    #expect(retried.version == 2)
    #expect(retried.issue == nil)
}

@Test func catalogVersionsSeparateListingChangesFromEvidenceChanges() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("交付.txt")
    try "交付安排：周五验收，周一上线。".write(to: file, atomically: true, encoding: .utf8)
    let library = try KnowledgeLibrary(directory: root.appendingPathComponent("library"))
    let snapshotBefore = await library.currentSnapshotVersion
    let evidenceBefore = await library.currentEvidenceVersion
    let document = try await library.importFile(file)
    let passage = try #require(document.passages.first)
    let snapshotAfterImport = await library.currentSnapshotVersion
    let evidenceAfterImport = await library.currentEvidenceVersion
    #expect(snapshotAfterImport > snapshotBefore)
    #expect(evidenceAfterImport > evidenceBefore)
    #expect(await library.areCurrent([passage.id]))

    let project = try await library.createProject(name: "交付项目")
    #expect(await library.currentSnapshotVersion == snapshotAfterImport + 1)
    #expect(await library.currentEvidenceVersion == evidenceAfterImport)
    try await library.assignDocument(document.id, to: project.id)
    #expect(await library.currentSnapshotVersion == snapshotAfterImport + 2)
    #expect(await library.currentEvidenceVersion == evidenceAfterImport)

    try "交付安排：周五验收，下周二上线。".write(to: file, atomically: true, encoding: .utf8)
    let replaced = try await library.importFile(file, replacing: document.id)
    #expect(await library.currentEvidenceVersion == evidenceAfterImport + 1)
    #expect(!(await library.areCurrent([passage.id])))
    let newPassage = try #require(replaced.passages.first { $0.version == replaced.version })
    #expect(await library.areCurrent([newPassage.id]))
    #expect(await library.resolve(passage.id).status == .superseded)

    try await library.remove(document.id)
    #expect(await library.resolve(newPassage.id).status == .removed)
    #expect(!(await library.areCurrent([newPassage.id])))
}
