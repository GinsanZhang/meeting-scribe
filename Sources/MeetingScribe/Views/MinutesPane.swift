import SwiftUI
import MeetingScribeCore

extension NoteKind {
    var title: String {
        switch self {
        case .topic: "当前议题"
        case .decision: "已达成共识"
        case .action: "待办事项"
        case .openQuestion: "未决问题"
        }
    }

    var symbol: String {
        switch self {
        case .topic: "square.stack.3d.up"
        case .decision: "checkmark.circle"
        case .action: "doc.text"
        case .openQuestion: "questionmark.circle"
        }
    }

    var accent: Color {
        self == .openQuestion ? MeetingTheme.apricot : MeetingTheme.teal
    }
}

struct EvidenceSelection: Identifiable {
    let id = UUID()
    let utteranceIDs: [UUID]
    let knowledge: [KnowledgePassage]
    var sourceTexts: [UUID: String] = [:]
    var focusText: String?
    var interpretation: String? = nil
    var cardID: UUID? = nil
}

struct MinutesPane: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let state: AssistantState
    var onLocateUtterance: ((UUID) -> Void)? = nil

    @EnvironmentObject private var drawer: WorkspaceDrawerController
    @State private var editing: AssistantNote?
    @State private var inlineEditingID: UUID?
    @State private var inlineDraft = ""
    @State private var inlineSaving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let topics = state.notes.filter { $0.kind == .topic }
                ForEach(topics) { topic in
                    topicBanner(topic)
                }

                let decisions = state.notes.filter { $0.kind == .decision }
                if !decisions.isEmpty {
                    decisionSection(decisions)
                }

                let actions = state.notes.filter { $0.kind == .action }
                if !actions.isEmpty {
                    actionSection(actions)
                }

                let questions = state.notes.filter { $0.kind == .openQuestion }
                if !questions.isEmpty {
                    openQuestionSection(questions)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $editing) { note in
            NoteEditor(session: session, record: record, note: note, onLocateUtterance: onLocateUtterance)
        }
    }

    private func topicBanner(_ note: AssistantNote) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)
            Text("当前议题 · \(note.text)")
                .font(.system(size: 14.5, weight: .semibold))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            noteMicroActions(note)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.teal.opacity(0.14), lineWidth: 1))
    }

    private func decisionSection(_ notes: [AssistantNote]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("已达成共识", systemImage: "checkmark.circle")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(notes) { note in
                    if inlineEditingID == note.id {
                        inlineEditorRow(for: note)
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(MeetingTheme.teal)
                                .frame(width: 5, height: 5)
                                .padding(.top, 7)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .top, spacing: 8) {
                                    Text(note.text)
                                        .font(.system(size: 14))
                                        .lineSpacing(3)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    statusChips(for: note)
                                }
                                noteMicroActions(note, allowInline: true)
                            }
                        }
                    }
                }
            }
            .padding(.leading, 4)
        }
    }

    private func actionSection(_ notes: [AssistantNote]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("待办事项", systemImage: "doc.text")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)
            VStack(spacing: 0) {
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                    if index > 0 { Divider().padding(.horizontal, 14) }
                    let ownerUtterance = record.speechEvidence(for: note.ownerUtteranceID).utterance
                    HStack(alignment: .center, spacing: 10) {
                        if let speaker = ownerUtterance?.speaker {
                            SpeakerAvatarBadge(speaker: speaker, size: 24)
                            Text("\(speaker.name) · ")
                                .font(.system(size: 13.5, weight: .semibold))
                            + Text(note.text)
                                .font(.system(size: 13.5))
                        } else {
                            if let firstID = note.utteranceIDs.first,
                               let firstSpeech = record.speechEvidence(for: firstID).utterance {
                                Text(formatTime(firstSpeech.start))
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(Color(red: 0.22, green: 0.48, blue: 0.78))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color(red: 0.22, green: 0.48, blue: 0.78).opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                            }
                            Text(note.text)
                                .font(.system(size: 13.5))
                        }
                        Spacer(minLength: 8)
                        noteMicroActions(note)
                        Text(actionBadgeText(for: note))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(actionBadgeForeground(for: note))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(actionBadgeBackground(for: note), in: Capsule())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
            }
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private func openQuestionSection(_ notes: [AssistantNote]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("未决问题", systemImage: "questionmark.circle")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(MeetingTheme.apricot)
            VStack(spacing: 8) {
                ForEach(notes) { note in
                    if inlineEditingID == note.id {
                        inlineEditorRow(for: note)
                    } else {
                        HStack(alignment: .center, spacing: 10) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(MeetingTheme.apricot)
                                .frame(width: 3, height: 18)
                            Text(note.text)
                                .font(.system(size: 14))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            statusChips(for: note)
                            noteMicroActions(note, allowInline: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.apricot.opacity(0.18), lineWidth: 1))
                    }
                }
            }
        }
    }

    private func inlineEditorRow(for note: AssistantNote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("修改纪要内容", text: $inlineDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                Text("我的修改")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MeetingTheme.tealTint, in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.teal, lineWidth: 1.5))

            HStack(spacing: 8) {
                Button {
                    let text = inlineDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    inlineSaving = true
                    Task {
                        let ok = await session.saveNote(
                            note.id,
                            text: text,
                            owner: note.ownerUtteranceID,
                            due: note.due,
                            confirmed: note.isConfirmed,
                            completed: note.isCompleted,
                            meetingID: record.id
                        )
                        inlineSaving = false
                        if ok {
                            session.setEditorDirty(note.id, false)
                            inlineEditingID = nil
                        }
                    }
                } label: {
                    Label("保存修改", systemImage: "checkmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(inlineSaving || inlineDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    session.setEditorDirty(note.id, false)
                    inlineEditingID = nil
                } label: {
                    Text("取消")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Spacer()
                Button("详细修订…") {
                    session.setEditorDirty(note.id, false)
                    inlineEditingID = nil
                    editing = note
                }
                .font(.caption)
                .buttonStyle(.link)
            }
        }
        .onChange(of: inlineDraft) { _, value in
            session.setEditorDirty(note.id, value != note.text)
        }
        .onDisappear {
            session.setEditorDirty(note.id, false)
        }
    }

    @ViewBuilder
    private func statusChips(for note: AssistantNote) -> some View {
        HStack(spacing: 5) {
            if note.isConfirmed {
                Text("已确认")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(MeetingTheme.tealTint, in: Capsule())
            }
            if note.needsReview {
                Text("需复核")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MeetingTheme.apricot)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(MeetingTheme.apricotTint, in: Capsule())
            }
            if note.isUserEdited {
                Text("我的修改")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(MeetingTheme.tealTint, in: Capsule())
            }
        }
    }

    private func noteMicroActions(_ note: AssistantNote, allowInline: Bool = false) -> some View {
        HStack(spacing: 6) {
            Button {
                drawer.openEvidence(
                    record: record,
                    selection: EvidenceSelection(
                        utteranceIDs: note.utteranceIDs,
                        knowledge: [],
                        sourceTexts: note.sourceTexts ?? [:],
                        focusText: note.text
                    ),
                    onLocate: onLocateUtterance
                )
            } label: {
                Text("依据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            Button {
                if allowInline {
                    if let previousID = inlineEditingID { session.setEditorDirty(previousID, false) }
                    inlineDraft = note.text
                    inlineEditingID = note.id
                } else {
                    editing = note
                }
            } label: {
                Text("编辑")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            if note.proposedUpdate != nil {
                Button {
                    drawer.openNoteMerge(record: record, note: note, onLocate: onLocateUtterance)
                } label: {
                    Label("新内容待合并", systemImage: "sparkle")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MeetingTheme.apricot)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MeetingTheme.apricotTint, in: Capsule())
                        .overlay(Capsule().stroke(MeetingTheme.apricot.opacity(0.24), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actionBadgeText(for note: AssistantNote) -> String {
        if note.isCompleted { return "已完成" }
        if let due = note.due, !due.isEmpty { return due }
        return note.isConfirmed ? "已确认" : "待确认"
    }

    private func actionBadgeForeground(for note: AssistantNote) -> Color {
        if note.isCompleted || note.isConfirmed { return MeetingTheme.teal }
        return .secondary
    }

    private func actionBadgeBackground(for note: AssistantNote) -> Color {
        if note.isCompleted || note.isConfirmed { return MeetingTheme.tealTint }
        return Color.black.opacity(0.05)
    }
}

private struct NoteEditor: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let note: AssistantNote
    var onLocateUtterance: ((UUID) -> Void)? = nil

    @State private var draft: String
    @State private var owner: UUID?
    @State private var due: String
    @State private var confirmed: Bool
    @State private var completed: Bool
    @State private var saving = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    init(session: MeetingSession, record: MeetingRecord, note: AssistantNote, onLocateUtterance: ((UUID) -> Void)? = nil) {
        self.session = session
        self.record = record
        self.note = note
        self.onLocateUtterance = onLocateUtterance
        _draft = State(initialValue: note.text)
        _owner = State(initialValue: note.ownerUtteranceID)
        _due = State(initialValue: note.due ?? "")
        _confirmed = State(initialValue: note.isConfirmed)
        _completed = State(initialValue: note.isCompleted)
    }

    var body: some View {
        HStack(spacing: 0) {
            leftEditorPane
            if let update = note.proposedUpdate {
                Divider()
                mergeComparisonPane(update: update)
                    .frame(width: 340)
            }
        }
        .frame(width: note.proposedUpdate == nil ? 540 : 880)
        .background(MeetingTheme.paper)
        .onChange(of: editorIsDirty) { _, dirty in session.setEditorDirty(note.id, dirty) }
        .onDisappear { session.setEditorDirty(note.id, false) }
    }

    private var leftEditorPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("修订纪要").font(.system(size: 20, weight: .semibold))
                if note.isUserEdited || editorIsDirty {
                    Text("我的修改")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MeetingTheme.teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MeetingTheme.tealTint, in: Capsule())
                }
                Spacer()
                if note.proposedUpdate == nil {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
            }
            Text("你的修改会保留。新的自动整理结果需要你确认后采用。")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextEditor(text: $draft)
                .font(.body)
                .padding(8)
                .frame(minHeight: 110)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.teal.opacity(0.6), lineWidth: 1.5))
                .accessibilityLabel("纪要内容")

            if note.kind == .action {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Picker("负责人", selection: $owner) {
                            Text("待确认").tag(nil as UUID?)
                            ForEach(ownerChoices) { speech in
                                Text(speech.speaker.name).tag(Optional(speech.id))
                            }
                        }
                        TextField("截止时间（未明确时留空）", text: $due)
                            .textFieldStyle(.roundedBorder)
                    }
                    Toggle("这项待办已完成", isOn: $completed).toggleStyle(.checkbox)
                }
                .padding(12)
                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
            }

            Toggle("已审阅并确认内容", isOn: $confirmed).toggleStyle(.checkbox)

            if !note.revisions.isEmpty {
                DisclosureGroup("历史修订（\(note.revisions.count)）") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(note.revisions.enumerated()), id: \.offset) { _, text in
                                Text(text)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxHeight: 90)
                }
            }

            if !note.revisionHistory.isEmpty {
                DisclosureGroup("修订详情（\(note.revisionHistory.count)）") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(note.revisionHistory.reversed()) { revision in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(revision.changedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                    Text(revision.text)
                                    if revision.kind == .action {
                                        Text("负责人：\(record.speechEvidence(for: revision.ownerUtteranceID).utterance?.speaker.name ?? "待确认") · 期限：\(revision.due ?? "待确认") · \(revision.isConfirmed ? "已确认" : "待确认") · \(revision.isCompleted ? "已完成" : "未完成")")
                                    }
                                    ForEach(revision.utteranceIDs, id: \.self) { sourceID in
                                        if let text = revision.sourceTexts?[sourceID] {
                                            Text("当时原话：\(text)")
                                        }
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxHeight: 100)
                }
            }

            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }

            HStack {
                Button(saveError == nil ? "取消" : "返回会议") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    saving = true
                    saveError = nil
                    Task {
                        let saved = await session.saveNote(
                            note.id,
                            text: draft,
                            owner: owner,
                            due: due.isEmpty ? nil : due,
                            confirmed: confirmed,
                            completed: completed,
                            meetingID: record.id
                        )
                        saving = false
                        if saved { dismiss() } else { saveError = session.issue ?? "修改尚未保存，请重试。" }
                    }
                } label: {
                    Label("保存修改", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
    }

    private func mergeComparisonPane(update: NoteProposal) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("新内容待合并", systemImage: "sparkle")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.primary, MeetingTheme.apricot)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                SecretaryCompanion(activity: .organizing, width: 84, height: 64)
                VStack(alignment: .leading, spacing: 6) {
                    Text("我整理了新信息，你的修改会保留。")
                        .font(.system(size: 13))
                        .lineSpacing(3)
                    StatusDotIndicator()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("原记录")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                Text(note.text)
                    .font(.system(size: 13.5))
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 6) {
                Text("新增信息")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 6))
                Text(update.text)
                    .font(.system(size: 13.5))
                    .textSelection(.enabled)
                if let due = update.due, !due.isEmpty {
                    Text("建议截止：\(due)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MeetingTheme.teal)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MeetingTheme.tealTint.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.teal.opacity(0.18), lineWidth: 1))

            HStack(spacing: 10) {
                Button {
                    saving = true
                    saveError = nil
                    Task {
                        let saved = await session.acceptNoteUpdate(note.id, meetingID: record.id)
                        saving = false
                        if saved { dismiss() } else { saveError = session.issue ?? "更新尚未保存，请重试。" }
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
                .disabled(saving)

                Button {
                    saving = true
                    Task {
                        let rejected = await session.rejectNoteUpdate(note.id, meetingID: record.id)
                        saving = false
                        if rejected { dismiss() }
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
                .disabled(saving)
            }

            if let firstID = update.utteranceIDs.first,
               let speech = record.speechEvidence(for: firstID).utterance {
                HStack(spacing: 8) {
                    Button("查看原话 ›") {
                        dismiss()
                        onLocateUtterance?(speech.id)
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                    Spacer()
                    WaveformPillPlayer(session: session, utterance: speech, meetingID: record.id)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(22)
        .background(MeetingTheme.assistantSurface)
    }

    private var editorIsDirty: Bool {
        draft != note.text || owner != note.ownerUtteranceID || due != (note.due ?? "")
            || confirmed != note.isConfirmed || completed != note.isCompleted
    }

    private var ownerChoices: [Utterance] {
        var seen = Set<String>()
        let selected = record.speechEvidence(for: owner).utterance.map { [$0] } ?? []
        return (selected + record.utterances).filter { seen.insert($0.speaker.id).inserted }
    }
}

struct EvidenceSheet: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let selection: EvidenceSelection
    var onLocateUtterance: ((UUID) -> Void)? = nil
    var onMarkIrrelevant: ((UUID) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        EvidencePanel(
            session: session,
            record: record,
            selection: selection,
            onLocateUtterance: onLocateUtterance,
            onMarkIrrelevant: onMarkIrrelevant,
            onDismiss: { dismiss() }
        )
        .frame(width: 780, height: 610)
    }
}

struct EvidencePanel: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let selection: EvidenceSelection
    var onLocateUtterance: ((UUID) -> Void)? = nil
    var onMarkIrrelevant: ((UUID) -> Void)? = nil
    var onDismiss: () -> Void

    @State private var tab: Int
    @State private var selectedPassageIndex = 0
    @State private var statuses: [UUID: KnowledgeEvidenceStatus] = [:]

    init(
        session: MeetingSession,
        record: MeetingRecord,
        selection: EvidenceSelection,
        onLocateUtterance: ((UUID) -> Void)? = nil,
        onMarkIrrelevant: ((UUID) -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.session = session
        self.record = record
        self.selection = selection
        self.onLocateUtterance = onLocateUtterance
        self.onMarkIrrelevant = onMarkIrrelevant
        self.onDismiss = onDismiss
        _tab = State(initialValue: selection.knowledge.isEmpty ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("查看依据", systemImage: "doc.text")
                    .font(.system(size: 21, weight: .semibold))
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .padding(7)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 8) {
                evidenceTabButton(index: 0, title: "知识库资料", icon: "square.stack.3d.up")
                evidenceTabButton(index: 1, title: "会议原话", icon: "waveform")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tab == 0 {
                        knowledgeTabContent
                    } else {
                        utteranceTabContent
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if selection.knowledge.count > 1 && tab == 0 {
                HStack(spacing: 8) {
                    Image(systemName: "paperclip")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("其他相关依据：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(selection.knowledge.enumerated()), id: \.element.id) { index, passage in
                        if index != selectedPassageIndex {
                            Button("\(passage.title) · 查看 ›") {
                                selectedPassageIndex = index
                            }
                            .font(.caption)
                            .buttonStyle(.link)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(MeetingTheme.cardBorder, lineWidth: 1))
            }

            HStack(spacing: 12) {
                Button {
                    onDismiss()
                } label: {
                    Label("返回建议", systemImage: "arrow.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                if let cardID = selection.cardID, let onMarkIrrelevant {
                    Button {
                        onMarkIrrelevant(cardID)
                        onDismiss()
                    } label: {
                        Label("这条依据不相关", systemImage: "xmark")
                            .font(.system(size: 14, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MeetingTheme.paper)
        .task {
            for passage in selection.knowledge {
                statuses[passage.id] = await session.resolveEvidence(passage.id)?.status ?? .missing
            }
        }
    }

    private func evidenceTabButton(index: Int, title: String, icon: String) -> some View {
        let selected = tab == index
        return Button {
            tab = index
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? MeetingTheme.teal : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(selected ? MeetingTheme.tealTint : MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? MeetingTheme.teal.opacity(0.32) : MeetingTheme.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var knowledgeTabContent: some View {
        if selection.knowledge.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("这条内容未引用知识库资料")
                    .font(.headline)
                Text("可切换到“会议原话”查看并回听对应的现场发言。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        } else {
            let passage = selection.knowledge[min(selectedPassageIndex, selection.knowledge.count - 1)]
            let projectTitle = projectName(for: passage.documentID)
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                Text(projectTitle.map { "\($0) / \(passage.title)" } ?? passage.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Text(passage.page.map { "第 \($0) 页" } ?? "第 \(passage.paragraph) 段 · v\(passage.version)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.05), in: Capsule())
            }

            if let status = statuses[passage.id], status != .current {
                Text(status == .removed ? "资料已移除，以下为当时引用的原文。" : status == .superseded ? "资料已更新，以下为当时引用的版本。" : "来源暂不可读取，以下为生成时保留的引用。")
                    .font(.caption)
                    .foregroundStyle(MeetingTheme.apricot)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 9))
            }

            let excerpt = EvidenceExcerpt.make(source: passage.text, focus: selection.focusText)
            VStack(alignment: .leading, spacing: 10) {
                Text(excerpt.isExactMatch ? "支持原文 · 浅青绿部分为逐字匹配" : "完整原文 · 未找到逐字匹配")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(excerpt.isExactMatch ? MeetingTheme.teal : .secondary)
                EvidenceTextView(source: passage.text, focus: selection.focusText)
                    .font(.system(size: 14.5))
                    .lineSpacing(6)
                    .textSelection(.enabled)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))

            if !selection.utteranceIDs.isEmpty {
                utteranceTabContent
            }
            interpretationBlock
        }
    }

    @ViewBuilder
    private var utteranceTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("关联的会议原话", systemImage: "waveform")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)

            if selection.utteranceIDs.isEmpty {
                Text("暂无关联的会议原话。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(selection.utteranceIDs, id: \.self) { id in
                    let evidence = record.speechEvidence(for: id, textAtGeneration: selection.sourceTexts[id])
                    if let utterance = evidence.utterance {
                        VStack(alignment: .leading, spacing: 8) {
                            if evidence.status != .current {
                                Text("转录已修订，以下保留当时的原话与语音范围。")
                                    .font(.caption)
                                    .foregroundStyle(MeetingTheme.apricot)
                            }
                            HStack(spacing: 8) {
                                Text(formatTime(utterance.start))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                SpeakerAvatarBadge(speaker: utterance.speaker, size: 20)
                                Text(utterance.speaker.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                WaveformPillPlayer(session: session, utterance: utterance, meetingID: record.id)
                                if let onLocateUtterance {
                                    Button {
                                        onDismiss()
                                        onLocateUtterance(utterance.id)
                                    } label: {
                                        Label("定位转录", systemImage: "scope")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            let sourceText = selection.sourceTexts[id] ?? utterance.text
                            EvidenceTextView(source: sourceText, focus: selection.focusText)
                                .font(.system(size: 14))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .padding(.leading, 42)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                        .task(id: SpeechClipKey(utterance, in: record.id)) {
                            await session.loadWaveform(utterance, in: record.id)
                        }
                    } else {
                        Text("这段原话暂不可读取，请返回会议核对记录。")
                            .font(.caption)
                            .foregroundStyle(MeetingTheme.apricot)
                    }
                }
            }
            if tab == 1 {
                interpretationBlock
            }
        }
    }

    @ViewBuilder
    private var interpretationBlock: some View {
        if let interpretation = selection.interpretation, !interpretation.isEmpty {
            HStack(alignment: .center, spacing: 12) {
                SecretaryImage().frame(width: 48, height: 38)
                VStack(alignment: .leading, spacing: 4) {
                    Text("秘书解读")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MeetingTheme.apricot)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(MeetingTheme.apricot.opacity(0.14), in: Capsule())
                    Text(interpretation)
                        .font(.system(size: 13.5))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                }
                Spacer()
            }
            .padding(12)
            .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.apricot.opacity(0.16), lineWidth: 1))
        }
    }

    private func projectName(for documentID: UUID) -> String? {
        guard let doc = session.knowledgeDocuments.first(where: { $0.id == documentID }),
              let projectID = doc.projectID else { return nil }
        return session.knowledgeProjects.first(where: { $0.id == projectID })?.name
    }
}

private struct EvidenceTextView: View {
    let source: String
    let focus: String?

    var body: some View {
        let excerpt = EvidenceExcerpt.make(source: source, focus: focus)
        Group {
            if excerpt.isExactMatch {
                Text(excerpt.prefix)
                + Text(highlightedMatch(excerpt.match))
                + Text(excerpt.suffix)
            } else {
                Text(excerpt.match)
            }
        }
    }

    private func highlightedMatch(_ text: String) -> AttributedString {
        var attr = AttributedString(text)
        attr.swiftUI.backgroundColor = MeetingTheme.tealHighlight
        attr.swiftUI.font = .system(size: 14.5, weight: .semibold)
        return attr
    }
}
