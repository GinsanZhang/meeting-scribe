import Foundation
import MeetingScribeCore

/// Synthetic content for reviewing the production exporter; no user meeting is read.
@main struct ExportCheck {
    static func main() async throws {
        let folder = URL(fileURLWithPath: "/private/tmp/meeting-scribe-export-check")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var record = MeetingRecord(title: "发布评审 · 合成排版样例", mode: .online)
        record.startedAt = Date(timeIntervalSince1970: 1_796_025_600)
        let opening = Utterance(text: "周五先验收，周一是否上线还需要确认测试结果。", start: 0, end: 4, source: .system, speaker: .remote)
        record.utterances = [opening]
        for index in 1...45 {
            let start = Double(index * 5)
            record.utterances.append(Utterance(text: "第 \(index) 条合成发言：核对交付日期、负责人、测试范围与发布条件，保留需要跟进的未决问题。",
                                               start: start, end: start + 4, source: .microphone, speaker: .you))
        }
        let assistant = MeetingAssistant(model: ExportModel(speechID: opening.id))
        await assistant.observe(record)
        let state = await assistant.snapshot()
        for format in [MeetingExportFormat.markdown, .pdf] {
            let destination = folder.appendingPathComponent("synthetic-meeting").appendingPathExtension(format == .pdf ? "pdf" : "md")
            try MeetingExporter().write(record: record, assistant: state, to: destination, format: format)
            print(destination.path)
        }
    }
}

private struct ExportModel: AssistantGenerating {
    let speechID: UUID
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        AssistantOutput(notes: [
            NoteProposal(kind: .topic, text: "确认发布安排与验收条件", utteranceIDs: [speechID]),
            NoteProposal(kind: .decision, text: "先完成验收，再确认上线时间", utteranceIDs: [speechID]),
            NoteProposal(kind: .action, text: "核对测试结果与验收范围", utteranceIDs: [speechID]),
            NoteProposal(kind: .openQuestion, text: "周一能否上线仍待测试结果确认", utteranceIDs: [speechID])
        ])
    }
}
