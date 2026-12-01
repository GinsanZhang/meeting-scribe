import SwiftUI
import UniformTypeIdentifiers
import MeetingScribeCore

struct ArchiveActions: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    @State private var deleting = false
    @State private var cleaningAudio = false
    @State private var exported = false
    @State private var exportFailure: String?
    @State private var addedToKnowledge = false
    var body: some View {
        Menu {
            Button("导出 Markdown") { export(.markdown) }
            Button("导出 PDF") { export(.pdf) }
            Button("将已确认纪要加入知识库") { Task { addedToKnowledge = await session.addConfirmedMinutesToKnowledge(record.id) } }
            Divider()
            Button("删除这场会议的录音…") { cleaningAudio = true }.disabled(record.audioRemovedAt != nil)
            Button("移入会议回收站…", role: .destructive) { deleting = true }
        } label: { Label("更多", systemImage: "ellipsis") }
        .menuStyle(.borderlessButton).fixedSize()
        .confirmationDialog("移入回收站？这场会议的录音、转录与纪要会一并移入，可从会议回收站恢复。已主动收录的知识资料独立保留。", isPresented: $deleting) {
            Button("移入回收站", role: .destructive) { Task { await session.trashMeeting(record.id) } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("删除这场会议的录音和回听缓存？此操作无法恢复。文字、纪要与知识资料仍保留。", isPresented: $cleaningAudio) {
            Button("删除录音", role: .destructive) { Task { await session.removeMeetingAudio(record.id) } }
            Button("取消", role: .cancel) {}
        }
        .alert("已导出", isPresented: $exported) { Button("完成", role: .cancel) {} }
        .alert("导出失败", isPresented: Binding(
            get: { exportFailure != nil },
            set: { if !$0 { exportFailure = nil } }
        )) {
            Button("完成", role: .cancel) {}
        } message: {
            Text(exportFailure ?? "无法写入导出文件，请检查目标位置后重试。")
        }
        .alert("已收录确认过的纪要", isPresented: $addedToKnowledge) { Button("完成", role: .cancel) {} }
    }

    private func export(_ format: MeetingExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = format == .pdf ? [.pdf] : [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = record.title.replacingOccurrences(of: "/", with: "-") + (format == .pdf ? ".pdf" : ".md")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let succeeded = await session.exportMeeting(record.id, to: url, format: format)
                if succeeded {
                    exported = true
                } else {
                    exportFailure = session.issue ?? "无法写入导出文件，请检查目标位置后重试。"
                }
            }
        }
    }
}

struct MeetingTrashSheet: View {
    @ObservedObject var session: MeetingSession
    @Environment(\.dismiss) private var dismiss
    @State private var deletingID: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text("会议回收站").font(.title2.bold()); Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.cancelAction) }
            Text("恢复后，录音、转录、纪要和已保存的身份关联会回到会议记录。").font(.callout).foregroundStyle(.secondary)
            if let issue = session.issue, issue.hasPrefix("回收站有 ") {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(issue).textSelection(.enabled)
                    Spacer()
                    Button("关闭提示") { session.dismissIssue() }.buttonStyle(.plain)
                }
                .font(.callout)
                .foregroundStyle(.orange)
                .padding(10)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            }
            if session.trashedRecords.isEmpty { ContentUnavailableView("回收站是空的", systemImage: "trash") }
            List(session.trashedRecords) { record in
                HStack(spacing: 10) {
                    Text(record.title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("恢复") { Task { await session.restoreMeeting(record.id) } }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("恢复会议：\(record.title)")
                    Button("彻底删除", role: .destructive) { deletingID = record.id }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("彻底删除会议：\(record.title)")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
        .padding(24).frame(width: 680, height: 420)
        .task { await session.loadDataManagement() }
        .confirmationDialog("彻底删除这场会议？", isPresented: Binding(
            get: { deletingID != nil },
            set: { if !$0 { deletingID = nil } }
        )) {
            Button("彻底删除", role: .destructive) {
                guard let deletingID else { return }
                Task { await session.permanentlyDeleteMeeting(deletingID) }
                self.deletingID = nil
            }
            Button("取消", role: .cancel) { deletingID = nil }
        } message: {
            Text("录音、转录、纪要和身份关联将被永久删除，不能恢复；主动收录到知识库的资料不受影响。")
        }
    }
}
