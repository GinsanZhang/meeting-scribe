import SwiftUI
import MeetingScribeCore

enum WorkspaceDrawerRoute: Identifiable {
    case speakerLink(utterance: Utterance, meetingID: UUID)
    case evidence(record: MeetingRecord, selection: EvidenceSelection, onLocate: ((UUID) -> Void)?, onMarkIrrelevant: ((UUID) -> Void)?)
    case noteMerge(record: MeetingRecord, note: AssistantNote, onLocate: ((UUID) -> Void)?)

    var id: String {
        switch self {
        case .speakerLink(let utterance, let meetingID):
            return "speaker-\(meetingID.uuidString)-\(utterance.id.uuidString)"
        case .evidence(_, let selection, _, _):
            return "evidence-\(selection.id.uuidString)"
        case .noteMerge(_, let note, _):
            return "merge-\(note.id.uuidString)"
        }
    }
}

@MainActor
final class WorkspaceDrawerController: ObservableObject {
    @Published var route: WorkspaceDrawerRoute?

    func openSpeakerLink(utterance: Utterance, meetingID: UUID) {
        route = .speakerLink(utterance: utterance, meetingID: meetingID)
    }

    func openEvidence(
        record: MeetingRecord,
        selection: EvidenceSelection,
        onLocate: ((UUID) -> Void)? = nil,
        onMarkIrrelevant: ((UUID) -> Void)? = nil
    ) {
        route = .evidence(record: record, selection: selection, onLocate: onLocate, onMarkIrrelevant: onMarkIrrelevant)
    }

    func openNoteMerge(
        record: MeetingRecord,
        note: AssistantNote,
        onLocate: ((UUID) -> Void)? = nil
    ) {
        route = .noteMerge(record: record, note: note, onLocate: onLocate)
    }

    func dismiss() {
        route = nil
    }
}

struct WorkspaceDrawerOverlay: View {
    @ObservedObject var controller: WorkspaceDrawerController
    @ObservedObject var session: MeetingSession
    let availableWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let route = controller.route {
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.07)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                    .accessibilityHidden(true)

                drawerContent(for: route)
                    .frame(width: drawerWidth(for: route))
                    .frame(maxHeight: .infinity)
                    .background(MeetingTheme.paper)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.black.opacity(0.08))
                            .frame(width: 1)
                    }
                    .shadow(color: .black.opacity(0.10), radius: 18, x: -6, y: 0)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: route.id)
        }
    }

    private func drawerWidth(for route: WorkspaceDrawerRoute) -> CGFloat {
        switch route {
        case .speakerLink:
            return min(680, max(500, availableWidth * 0.58))
        case .evidence:
            return min(740, max(540, availableWidth * 0.63))
        case .noteMerge:
            return min(460, max(380, availableWidth * 0.39))
        }
    }

    @ViewBuilder
    private func drawerContent(for route: WorkspaceDrawerRoute) -> some View {
        switch route {
        case .speakerLink(let utterance, let meetingID):
            SpeakerLinkPanel(
                session: session,
                utterance: utterance,
                meetingID: meetingID,
                onDismiss: { close() }
            )
        case .evidence(let record, let selection, let onLocate, let onMarkIrrelevant):
            EvidencePanel(
                session: session,
                record: record,
                selection: selection,
                onLocateUtterance: onLocate,
                onMarkIrrelevant: onMarkIrrelevant,
                onDismiss: { close() }
            )
        case .noteMerge(let record, let note, let onLocate):
            NoteMergePanel(
                session: session,
                record: record,
                note: note,
                onLocateUtterance: onLocate,
                onDismiss: { close() }
            )
        }
    }

    private func close() {
        if reduceMotion {
            controller.dismiss()
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                controller.dismiss()
            }
        }
    }
}

struct NoteMergePanel: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let note: AssistantNote
    var onLocateUtterance: ((UUID) -> Void)? = nil
    var onDismiss: () -> Void

    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("新内容待合并", systemImage: "sparkle")
                    .font(.system(size: 19, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.primary, MeetingTheme.apricot)
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(7)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 12) {
                SecretaryCompanion(activity: .organizing, width: 92, height: 68)
                VStack(alignment: .leading, spacing: 6) {
                    Text("我整理了新信息，你的修改会保留。")
                        .font(.system(size: 13.5, weight: .medium))
                        .lineSpacing(3)
                    StatusDotIndicator()
                }
                Spacer(minLength: 0)
            }

            if let update = note.proposedUpdate {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("原记录")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            Text(note.text)
                                .font(.system(size: 13.5))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.03), in: RoundedRectangle(cornerRadius: 11))

                        VStack(alignment: .leading, spacing: 6) {
                            Text("新增信息")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MeetingTheme.teal)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 6))
                            Text(update.text)
                                .font(.system(size: 13.5))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                            if let due = update.due, !due.isEmpty {
                                Text("建议截止：\(due)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(MeetingTheme.teal)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeetingTheme.tealTint.opacity(0.75), in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(MeetingTheme.teal.opacity(0.20), lineWidth: 1))

                        VStack(alignment: .leading, spacing: 10) {
                            Label(note.kind == .action ? "待办更新建议" : "纪要更新建议", systemImage: "doc.text")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MeetingTheme.apricot)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(MeetingTheme.apricotTint, in: Capsule())

                            Text(update.text + (update.due.map { " · 建议截止：\($0)" } ?? ""))
                                .font(.system(size: 14, weight: .semibold))
                                .lineSpacing(3)

                            HStack(spacing: 10) {
                                Button {
                                    busy = true
                                    errorMessage = nil
                                    Task {
                                        let saved = await session.acceptNoteUpdate(note.id, meetingID: record.id)
                                        busy = false
                                        if saved { onDismiss() } else { errorMessage = session.issue ?? "更新尚未保存，请重试。" }
                                    }
                                } label: {
                                    Label("采用更新", systemImage: "checkmark")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)

                                Button {
                                    busy = true
                                    errorMessage = nil
                                    Task {
                                        let rejected = await session.rejectNoteUpdate(note.id, meetingID: record.id)
                                        busy = false
                                        if rejected { onDismiss() }
                                    }
                                } label: {
                                    Label("暂不合并", systemImage: "xmark")
                                        .font(.system(size: 13, weight: .medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)
                            }
                        }
                        .padding(14)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))

                        if let firstID = update.utteranceIDs.first,
                           let speech = record.speechEvidence(for: firstID).utterance {
                            HStack(spacing: 8) {
                                Button("查看原话 ›") {
                                    onDismiss()
                                    onLocateUtterance?(speech.id)
                                }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.link)
                                Spacer()
                                WaveformPillPlayer(session: session, utterance: speech, meetingID: record.id)
                            }
                            .padding(12)
                            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                            .task(id: SpeechClipKey(speech, in: record.id)) {
                                await session.loadWaveform(speech, in: record.id)
                            }
                        }

                        if !note.revisionHistory.isEmpty {
                            DisclosureGroup("修订记录（\(note.revisionHistory.count)）") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(note.revisionHistory.reversed()) { revision in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(revision.changedAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            Text(revision.text)
                                                .font(.caption)
                                                .textSelection(.enabled)
                                        }
                                        .padding(.vertical, 4)
                                    }
                                }
                                .padding(.top, 6)
                            }
                            .padding(12)
                            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                        }
                    }
                }
            } else {
                Text("当前没有待合并的新增更新。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(MeetingTheme.apricot)
            }
        }
        .padding(22)
        .background(MeetingTheme.assistantSurface)
    }
}
