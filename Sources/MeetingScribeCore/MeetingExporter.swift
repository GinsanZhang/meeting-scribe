import Foundation
import AppKit
import CoreText

public enum MeetingExportFormat: String, Sendable { case markdown, pdf }

public struct MeetingExporter: Sendable {
    public init() {}
    public func write(record: MeetingRecord, assistant: AssistantState, to url: URL, format: MeetingExportFormat) throws {
        let text = markdown(record: record, assistant: assistant)
        switch format {
        case .markdown: try Data(text.utf8).write(to: url, options: .atomic)
        case .pdf: try pdf(text).write(to: url, options: .atomic)
        }
    }

    private func markdown(record: MeetingRecord, assistant: AssistantState) -> String {
        var lines = ["# \(record.title)", "", "会议时间：\(record.startedAt?.formatted(date: .numeric, time: .shortened) ?? "未记录")", ""]
        if let background = record.background?.trimmingCharacters(in: .whitespacesAndNewlines), !background.isEmpty {
            lines += ["## 会议背景", "", background, ""]
        }
        if let goals = record.goals?.trimmingCharacters(in: .whitespacesAndNewlines), !goals.isEmpty {
            lines += ["## 会议目标", "", goals, ""]
        }
        for kind in NoteKind.allCases {
            let title: String
            switch kind { case .topic: title = "当前议题"; case .decision: title = "已达成共识"; case .action: title = "待办事项"; case .openQuestion: title = "未决问题" }
            lines += ["## \(title)", ""]
            let notes = assistant.notes.filter { $0.kind == kind }
            if notes.isEmpty { lines += ["暂无记录", ""] }
            for note in notes {
                let evidence = note.utteranceIDs.map { record.speechEvidence(for: $0, textAtGeneration: note.sourceTexts?[$0]) }
                let needsReview = note.needsReview || evidence.contains { $0.status != .current }
                let confirmation = needsReview ? "待复核" : note.isConfirmed ? "已确认" : "待确认"
                lines.append("- \(note.text)（\(confirmation)）")
                if kind == .action {
                    let owner = record.speechEvidence(for: note.ownerUtteranceID).utterance?.speaker.name ?? "待确认"
                    lines.append("  负责人：\(owner)；期限：\(note.due ?? "待确认")；\(note.isCompleted ? "已完成" : "未完成")")
                }
                if note.proposedUpdate != nil { lines.append("  有尚未采用的新建议，请复核。") }
                if needsReview { lines.append("  原话已修正，纪要需要复核。") }
                for item in evidence {
                    if let speech = item.utterance {
                        let label = item.status == .current ? "依据" : "当时原话（转录已修订）"
                        lines.append("  \(label)：[\(timestamp(speech.start))] \(speech.speaker.name)：\(speech.text)")
                    } else { lines.append("  部分原话依据暂不可读取，请核对原会议。") }
                }
                lines.append("")
            }
        }
        lines += ["## 秘书问答与建议", ""]
        if assistant.conversation.isEmpty && assistant.assistance.isEmpty {
            lines += ["暂无记录", ""]
        } else {
            for exchange in assistant.conversation {
                lines.append("- 你问：\(exchange.question)（\(answerStatusLabel(exchange.status))）")
                let answerText = exchange.text.isEmpty ? "尚未生成答案" : exchange.text
                lines.append("  秘书：\(answerText)")
                appendAssistantEvidence(
                    utteranceIDs: exchange.utteranceIDs,
                    sourceTexts: exchange.sourceTexts,
                    knowledge: exchange.knowledge,
                    record: record,
                    to: &lines
                )
                lines.append("")
            }
            for card in assistant.assistance {
                let kind = assistanceKindLabel(card.kind)
                let dismissed = card.isDismissed ? " · 已忽略" : ""
                let asked = card.isAsked ? " · 已问，尚待回答" : ""
                lines.append("- \(kind)：\(card.question)（\(assistanceStatusLabel(card.status))\(dismissed)\(asked)）")
                lines.append("  秘书：\(card.text)")
                appendAssistantEvidence(
                    utteranceIDs: card.utteranceIDs,
                    sourceTexts: card.sourceTexts,
                    knowledge: card.knowledge,
                    record: record,
                    to: &lines
                )
                lines.append("")
            }
        }
        lines += ["## 逐字稿", ""]
        lines += record.utterances.map { "[\(timestamp($0.start))] \($0.speaker.name)：\($0.text)" }
        return lines.joined(separator: "\n") + "\n"
    }

    private func appendAssistantEvidence(
        utteranceIDs: [UUID],
        sourceTexts: [UUID: String]?,
        knowledge: [KnowledgePassage],
        record: MeetingRecord,
        to lines: inout [String]
    ) {
        for id in utteranceIDs {
            let evidence = record.speechEvidence(for: id, textAtGeneration: sourceTexts?[id])
            guard let speech = evidence.utterance else {
                lines.append("  原话依据暂不可读取，请核对原会议。")
                continue
            }
            let label = evidence.status == .current ? "原话依据" : "当时原话（转录已修订）"
            lines.append("  \(label)：[\(timestamp(speech.start))] \(speech.speaker.name)：\(speech.text)")
        }
        for passage in knowledge {
            let page = passage.page.map { "，第 \($0) 页" } ?? ""
            lines.append("  资料依据：\(passage.title)（第 \(passage.paragraph) 段\(page)）")
        }
    }

    private func assistanceKindLabel(_ kind: AssistanceKind) -> String {
        switch kind {
        case .question: "会议问题"
        case .reminder: "提醒"
        case .followUp: "建议追问"
        }
    }

    private func assistanceStatusLabel(_ status: AssistanceStatus) -> String {
        switch status {
        case .preparing: "正在准备"
        case .ready: "已就绪"
        case .insufficientEvidence: "依据不足"
        case .resolved: "现场已回答"
        case .stale: "需要更新"
        case .failed: "准备失败"
        }
    }

    private func answerStatusLabel(_ status: AnswerStatus) -> String {
        switch status {
        case .preparing: "正在准备"
        case .ready: "已就绪"
        case .insufficientEvidence: "依据不足"
        case .failed: "请求失败"
        case .cancelled: "已取消"
        case .stale: "需要更新"
        }
    }

    private func timestamp(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0, time < Double(Int.max) else { return "--:--" }
        let value = Int(time)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    private func pdf(_ markdown: String) throws -> Data {
        let text = NSMutableAttributedString(string: "")
        for line in markdown.components(separatedBy: "\n") {
            let title = line.hasPrefix("# ")
            let heading = line.hasPrefix("## ")
            let clean = title ? String(line.dropFirst(2)) : heading ? String(line.dropFirst(3)) : line
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            paragraph.paragraphSpacing = heading ? 9 : 5
            text.append(NSAttributedString(string: clean + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: title ? 22 : heading ? 16 : 11, weight: title || heading ? .semibold : .regular),
                .paragraphStyle: paragraph,
                .foregroundColor: heading ? NSColor(red: 0.04, green: 0.43, blue: 0.38, alpha: 1) : NSColor.black
            ]))
        }
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { throw ArchiveError.invalidAudio }
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: CGRect(x: 48, y: 48, width: 499, height: 746), transform: nil)
        var offset = 0
        var pageNumber = 1
        let plain = text.string as NSString
        while offset < text.length {
            context.beginPDFPage(nil)
            var frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else { context.endPDFPage(); context.closePDF(); throw WorkspaceError.invalidTransition }
            var length = visible.length
            if offset + length < text.length, plain.character(at: offset + length - 1) != 10 {
                let newline = plain.range(of: "\n", options: .backwards, range: NSRange(location: offset, length: length))
                if newline.location != NSNotFound {
                    let completeLength = newline.location + 1 - offset
                    let completeText = plain.substring(with: NSRange(location: offset, length: completeLength))
                    // Keep a short paragraph together; a paragraph longer than a whole page must still advance.
                    if !completeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        length = completeLength
                        frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: length), path, nil)
                    }
                }
            }
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = .zero
            CTFrameDraw(frame, context)
            context.restoreGState()
            let footer = CTLineCreateWithAttributedString(NSAttributedString(string: "\(pageNumber)", attributes: [
                .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray
            ]))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: 297 - CTLineGetTypographicBounds(footer, nil, nil, nil) / 2, y: 24)
            CTLineDraw(footer, context)
            context.endPDFPage()
            offset += length
            pageNumber += 1
        }
        context.closePDF()
        return data as Data
    }
}
