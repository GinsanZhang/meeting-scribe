import SwiftUI
import UniformTypeIdentifiers
import MeetingScribeCore

@MainActor
enum ArchiveExportHelper {
    static func export(
        record: MeetingRecord,
        format: MeetingExportFormat,
        session: MeetingSession,
        onSuccess: @escaping () -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = format == .pdf ? [.pdf] : [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = record.title.replacingOccurrences(of: "/", with: "-") + (format == .pdf ? ".pdf" : ".md")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let succeeded = await session.exportMeeting(record.id, to: url, format: format)
                if succeeded {
                    onSuccess()
                } else {
                    onFailure(session.issue ?? "无法写入导出文件，请检查目标位置后重试。")
                }
            }
        }
    }
}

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
        ArchiveExportHelper.export(
            record: record,
            format: format,
            session: session,
            onSuccess: { exported = true },
            onFailure: { exportFailure = $0 }
        )
    }
}

struct MeetingTrashSheet: View {
    @ObservedObject var session: MeetingSession
    @Environment(\.dismiss) private var dismiss
    @State private var deletingID: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .frame(width: 34, height: 34)
                    .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("会议回收站").font(.system(size: 20, weight: .semibold))
                    Text("恢复后，录音、转录、纪要和已保存的身份关联会回到会议记录。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Text("完成")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            if let issue = session.issue, issue.hasPrefix("回收站有 ") {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(issue).textSelection(.enabled)
                    Spacer()
                    Button("关闭提示") { session.dismissIssue() }.buttonStyle(.plain)
                }
                .font(.callout)
                .foregroundStyle(MeetingTheme.apricot)
                .padding(11)
                .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.apricot.opacity(0.22), lineWidth: 1))
            }

            if session.trashedRecords.isEmpty {
                ContentUnavailableView("回收站是空的", systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(session.trashedRecords) { record in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.title)
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "准备未完成")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Button("恢复") { Task { await session.restoreMeeting(record.id) } }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("恢复会议：\(record.title)")

                                Button("彻底删除", role: .destructive) { deletingID = record.id }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("彻底删除会议：\(record.title)")
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 680, height: 440)
        .background(MeetingTheme.paper)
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
