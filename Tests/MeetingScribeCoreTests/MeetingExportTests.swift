import Foundation
import PDFKit
import Testing
import MeetingScribeCore

@Test func markdownExportPreservesUnresolvedQuestionsAndTaskConfirmation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var record = MeetingRecord(title: "发布审阅", mode: .online)
    let speech = Utterance(text: "谁来验收还没确定", start: 2, end: 3, source: .system, speaker: .remote)
    record.utterances = [speech]
    let assistant = MeetingAssistant(model: ExportFixtureModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .openQuestion, text: "验收负责人待确认", utteranceIDs: [speech.id]),
        NoteProposal(kind: .action, text: "执行验收", utteranceIDs: [speech.id])
    ])))
    await assistant.observe(record)
    let file = root.appendingPathComponent("会议.md")
    try MeetingExporter().write(record: record, assistant: await assistant.snapshot(), to: file, format: .markdown)
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(text.contains("## 未决问题"))
    #expect(text.contains("验收负责人待确认"))
    #expect(text.contains("负责人：待确认"))
    #expect(text.contains("未完成"))
    #expect(text.contains("[00:02] 对方：谁来验收还没确定"))
}

@Test func markdownExportPreservesAssistantQuestionsSuggestionsAndStatuses() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var record = MeetingRecord(title: "秘书问答导出", mode: .online)
    let sourceSpeech = Utterance(text: "客户确认尚未完成", start: 4, end: 5, source: .system, speaker: .remote)
    record.utterances = [sourceSpeech]
    let conversationID = UUID()
    let assistanceID = UUID()
    let passageID = UUID()
    let documentID = UUID()
    let stateJSON: [String: Any] = [
        "conversation": [[
            "id": conversationID.uuidString,
            "question": "客户确认了吗？",
            "text": "目前没有找到客户确认记录。",
            "status": "insufficientEvidence",
            "utteranceIDs": [sourceSpeech.id.uuidString],
            "knowledge": [[
                "id": passageID.uuidString,
                "documentID": documentID.uuidString,
                "version": 1,
                "title": "验收条款",
                "text": "测试通过并取得客户书面确认后才可验收。",
                "paragraph": 2,
                "page": 3
            ]]
        ]],
        "assistance": [[
            "id": assistanceID.uuidString,
            "kind": "followUp",
            "question": "是否需要追问客户确认时间？",
            "text": "建议确认客户书面确认的时间点。",
            "status": "ready",
            "utteranceIDs": [],
            "passageIDs": [],
            "isDismissed": false,
            "isAsked": false
        ]]
    ]
    let state = try JSONDecoder().decode(AssistantState.self, from: JSONSerialization.data(withJSONObject: stateJSON))
    let file = root.appendingPathComponent("会议.md")
    try MeetingExporter().write(record: record, assistant: state, to: file, format: .markdown)
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(text.contains("## 秘书问答与建议"))
    #expect(text.contains("客户确认了吗？"))
    #expect(text.contains("依据不足"))
    #expect(text.contains("原话依据："))
    #expect(text.contains("客户确认尚未完成"))
    #expect(text.contains("资料依据：验收条款（第 2 段，第 3 页）"))
    #expect(text.contains("是否需要追问客户确认时间？"))
    #expect(text.contains("已就绪"))
}

@Test func exportToAnUnavailableDestinationFailsWithoutReportingSuccess() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var record = MeetingRecord(title: "导出失败", mode: .online)
    record.utterances = [Utterance(text: "保留会议内容", start: 0, end: 1, source: .system, speaker: .remote)]
    let unavailable = root.appendingPathComponent("missing").appendingPathComponent("会议.md")

    #expect(throws: (any Error).self) {
        try MeetingExporter().write(record: record, assistant: AssistantState(), to: unavailable, format: .markdown)
    }
    #expect(!FileManager.default.fileExists(atPath: unavailable.path))
}

private struct ExportFixtureModel: AssistantGenerating {
    let output: AssistantOutput
    func generate(_ context: AssistantContext) async throws -> AssistantOutput { output }
}

@Test func aLongPDFExportIncludesTheLastUtteranceOnLaterPages() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var record = MeetingRecord(title: "长会议导出", mode: .online)
    record.utterances = (0..<180).map { Utterance(text: "这是第 \($0) 条发言，讨论验收和发布条件。", start: Double($0), end: Double($0 + 1), source: .system, speaker: .remote) }
    let url = root.appendingPathComponent("会议.pdf")
    try MeetingExporter().write(record: record, assistant: AssistantState(), to: url, format: .pdf)
    let pdf = try #require(PDFDocument(url: url))
    #expect(pdf.pageCount > 1)
    #expect(pdf.string?.contains("这是第 179 条发言") == true)
    #expect(pdf.string?.contains("未决问题") == true)
}

@Test func aPDFPageDoesNotStartWithTheTailOfAShortUtterance() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var record = MeetingRecord(title: "分页核对", mode: .online)
    record.utterances = (1...45).map { index in
        Utterance(text: "第 \(index) 条发言：核对交付日期、负责人、测试范围与发布条件，保留需要跟进的未决问题。",
                  start: Double(index * 5), end: Double(index * 5 + 4), source: .system, speaker: .remote)
    }
    let url = root.appendingPathComponent("分页.pdf")
    try MeetingExporter().write(record: record, assistant: AssistantState(), to: url, format: .pdf)
    let pdf = try #require(PDFDocument(url: url))
    #expect(pdf.pageCount > 1)
    for index in 1..<pdf.pageCount {
        let firstLine = pdf.page(at: index)?.string?.split(separator: "\n").first.map(String.init) ?? ""
        #expect(firstLine.hasPrefix("["), "第 \(index + 1) 页以完整发言开始：\(firstLine)")
    }
    #expect(pdf.string?.contains("第 45 条发言") == true)
}

@Test func exportingAMinuteAfterSpeechReflowKeepsItsOriginalEvidenceAndOwner() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var workspace = MeetingWorkspace(title: "原话修订后导出", mode: .online)
    try workspace.start(at: Date())
    let original = Utterance(text: "我周五提交报告", start: 0, end: 3, source: .microphone, speaker: SpeakerIdentity(id: "contact-test", name: "陈宇"))
    try workspace.append(original)
    let assistant = MeetingAssistant(model: ExportFixtureModel(output: AssistantOutput(notes: [
        NoteProposal(kind: .action, text: "提交报告", utteranceIDs: [original.id], ownerUtteranceID: original.id, due: "周五")
    ])))
    await assistant.observe(workspace.record)
    let noteID = try #require(await assistant.snapshot().notes.first?.id)
    try await assistant.confirmNote(noteID)
    try workspace.retireSpeech([original.id])
    try workspace.append(Utterance(text: "报告期限改为周一", start: 0, end: 5, source: .microphone, speaker: .you))
    let file = root.appendingPathComponent("会议.md")
    try MeetingExporter().write(record: workspace.record, assistant: await assistant.snapshot(), to: file, format: .markdown)
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(text.contains("负责人：陈宇"))
    #expect(text.contains("我周五提交报告"))
    #expect(text.contains("当时原话"))
    #expect(text.contains("报告期限改为周一"))
    #expect(text.contains("（待复核）"))
    #expect(!text.contains("（已确认）"))
}

@Test func markdownExportIncludesMeetingBackgroundAndGoalsWhenProvided() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var record = MeetingRecord(title: "方案评审", mode: .online,
                               background: "背景：客户要求月底上线。", goals: "目标：确认上线日期与负责人。")
    record.utterances = [Utterance(text: "周五确认上线", start: 0, end: 1, source: .system, speaker: .remote)]
    let file = root.appendingPathComponent("会议.md")
    try MeetingExporter().write(record: record, assistant: AssistantState(), to: file, format: .markdown)
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(text.contains("## 会议背景"))
    #expect(text.contains("背景：客户要求月底上线。"))
    #expect(text.contains("## 会议目标"))
    #expect(text.contains("目标：确认上线日期与负责人。"))
    #expect(text.range(of: "## 会议背景")!.lowerBound < text.range(of: "## 会议目标")!.lowerBound)
}
