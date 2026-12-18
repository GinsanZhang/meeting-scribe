import SwiftUI
import MeetingScribeCore

struct SourceIssuesView: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    var body: some View {
        if let issues = record.sourceIssues, !issues.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(issues) { issue in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: issue.end == nil ? "exclamationmark.triangle" : "checkmark.circle")
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(issue.source == .microphone ? "麦克风" : "系统声音") · \(formatTime(issue.start)) — \(issue.end.map(formatTime) ?? (record.phase == .recording ? "尚未恢复" : "会议结束"))")
                                .font(.caption.weight(.semibold))
                            Text(issue.message).font(.caption).textSelection(.enabled)
                            if issue.source == .microphone, issue.end == nil, record.phase == .recording {
                                AudioInputPicker(session: session)
                            }
                        }
                        Spacer()
                        if issue.end == nil, record.phase == .recording, session.record?.id == record.id {
                            Button("重试音源") { Task { await session.retrySource(issue.source) } }.font(.caption)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.apricot.opacity(0.20), lineWidth: 1))
        }
        if let issues = record.processingIssues, !issues.isEmpty {
            DisclosureGroup("有 \(issues.count) 段处理未完成 · 查看并回听") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(issues) { issue in
                            Text(issue.kind == .transcription ? "转录未完成" : "说话人识别未完成")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MeetingTheme.apricot)
                            SpeechSnippetRow(session: session,
                                utterance: Utterance(id: issue.id, text: issue.message, start: issue.start, end: issue.end,
                                                     source: issue.source, speaker: issue.source == .microphone ? .you : .remote),
                                meetingID: record.id, allowsAssociation: false)
                            if issue.kind == .transcription, [.review, .archived].contains(record.phase), record.audioRemovedAt == nil {
                                Button(session.retryingTranscriptionIDs.contains(issue.id) ? "正在重新转录…" : "重新转录此片段") {
                                    Task { await session.retryTranscription(issue.id, meetingID: record.id) }
                                }
                                .disabled(session.retryingTranscriptionIDs.contains(issue.id))
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }.frame(maxHeight: 180)
                Text(record.audioRemovedAt == nil ? "可回听原音核对；已有文字与纪要继续保留。" : "录音已清理，无法回听此区间。")
                    .font(.caption).foregroundStyle(.secondary)
                if record.audioRemovedAt == nil, [.review, .archived].contains(record.phase) {
                    Text("重新转录会将该片段音频发送至硅基流动，并可能产生服务费用。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.apricot.opacity(0.20), lineWidth: 1))
        }
    }
}
