import SwiftUI
import MeetingScribeCore

extension NoteKind {
    var title: String {
        switch self { case .topic: "当前议题"; case .decision: "已达成共识"; case .action: "待办事项"; case .openQuestion: "未决问题" }
    }
    var symbol: String {
        switch self { case .topic: "square.stack.3d.up"; case .decision: "checkmark.circle"; case .action: "doc.text"; case .openQuestion: "questionmark.circle" }
    }
    var accent: Color { self == .openQuestion ? .orange : .teal }
}

struct EvidenceSelection: Identifiable {
    let id = UUID()
    let utteranceIDs: [UUID]
    let knowledge: [KnowledgePassage]
    var sourceTexts: [UUID: String] = [:]
    var focusText: String?
}

struct MinutesPane: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let state: AssistantState
    @State private var editing: AssistantNote?
    @State private var evidence: EvidenceSelection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(NoteKind.allCases, id: \.self) { kind in
                    let notes = state.notes.filter { $0.kind == kind }
                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Label(kind.title, systemImage: kind.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(kind.accent)
                            ForEach(notes) { note in
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(note.text).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                                    HStack(spacing: 10) {
                                        if note.isConfirmed { Text("已确认").font(.caption2).foregroundStyle(.teal) }
                                        if note.needsReview { Text("原话已修正 · 需要复核").font(.caption2).foregroundStyle(.orange) }
                                        if note.isUserEdited { Text("已修订").font(.caption2).foregroundStyle(.secondary) }
                                        Button("依据") { evidence = EvidenceSelection(utteranceIDs: note.utteranceIDs, knowledge: [], sourceTexts: note.sourceTexts ?? [:], focusText: note.text) }
                                        Button("编辑") { editing = note }
                                        if note.proposedUpdate != nil {
                                            Button("有更新 · 查看对照") { editing = note }.foregroundStyle(.orange)
                                        }
                                    }.font(.caption).buttonStyle(.link)
                                    if kind == .action {
                                        Text("负责人：\(record.speechEvidence(for: note.ownerUtteranceID).utterance?.speaker.name ?? "待确认") · 期限：\(note.due ?? "待确认") · \(note.isCompleted ? "已完成" : "未完成")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(kind == .decision ? 0 : 11)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(noteBackground(for: kind), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $editing) { note in NoteEditor(session: session, record: record, note: note) }
        .sheet(item: $evidence) { EvidenceSheet(session: session, record: record, selection: $0) }
    }

    private func noteBackground(for kind: NoteKind) -> Color {
        switch kind {
        case .topic: Color.teal.opacity(0.09)
        case .decision: .clear
        case .action: Color.white.opacity(0.65)
        case .openQuestion: Color.orange.opacity(0.08)
        }
    }
}

private struct NoteEditor: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let note: AssistantNote
    @State private var draft: String
    @State private var owner: UUID?
    @State private var due: String
    @State private var confirmed: Bool
    @State private var completed: Bool
    @State private var saving = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss
    init(session: MeetingSession, record: MeetingRecord, note: AssistantNote) {
        self.session = session; self.record = record; self.note = note
        _draft = State(initialValue: note.text)
        _owner = State(initialValue: note.ownerUtteranceID)
        _due = State(initialValue: note.due ?? "")
        _confirmed = State(initialValue: note.isConfirmed)
        _completed = State(initialValue: note.isCompleted)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("修订纪要").font(.title2.bold())
            Text("你的修改会保留。新的自动整理结果需要你确认后采用。").font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $draft).font(.body).frame(minHeight: 110).border(.quaternary).accessibilityLabel("纪要内容")
            if note.kind == .action {
                Picker("负责人", selection: $owner) {
                    Text("待确认").tag(nil as UUID?)
                    ForEach(ownerChoices) { speech in Text(speech.speaker.name).tag(Optional(speech.id)) }
                }
                TextField("期限（未明确时留空）", text: $due).textFieldStyle(.roundedBorder)
                Toggle("这项待办已完成", isOn: $completed).toggleStyle(.checkbox)
            }
            Toggle("已审阅并确认内容", isOn: $confirmed).toggleStyle(.checkbox)
            if let update = note.proposedUpdate {
                Text("秘书的新建议").font(.headline)
                Text(update.text).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.teal.opacity(0.06))
                Button("采用这条更新") {
                    saving = true; saveError = nil
                    Task {
                        let saved = await session.acceptNoteUpdate(note.id, meetingID: record.id)
                        saving = false
                        if saved { dismiss() } else { saveError = session.issue ?? "更新尚未保存，请重试。" }
                    }
                }.disabled(saving)
            }
            if !note.revisions.isEmpty {
                DisclosureGroup("历史修订（\(note.revisions.count)）") {
                    ScrollView { VStack(alignment: .leading, spacing: 8) { ForEach(Array(note.revisions.enumerated()), id: \.offset) { _, text in Text(text).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) } } }.frame(maxHeight: 100)
                }
            }
            if !note.revisionHistory.isEmpty {
                DisclosureGroup("修订详情（\(note.revisionHistory.count)）") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(note.revisionHistory.reversed()) { revision in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(revision.changedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2)
                                    Text(revision.text)
                                    if revision.kind == .action {
                                        Text("负责人：\(record.speechEvidence(for: revision.ownerUtteranceID).utterance?.speaker.name ?? "待确认") · 期限：\(revision.due ?? "待确认") · \(revision.isConfirmed ? "已确认" : "待确认") · \(revision.isCompleted ? "已完成" : "未完成")")
                                    }
                                    ForEach(revision.utteranceIDs, id: \.self) { sourceID in
                                        if let text = revision.sourceTexts?[sourceID] { Text("当时原话：\(text)") }
                                    }
                                }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }.frame(maxHeight: 100)
                }
            }
            if let saveError { Text(saveError).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
            HStack {
                Button(saveError == nil ? "取消" : "返回会议") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存修改") {
                    saving = true; saveError = nil
                    Task {
                    let saved = await session.saveNote(note.id, text: draft, owner: owner, due: due.isEmpty ? nil : due, confirmed: confirmed, completed: completed, meetingID: record.id)
                    saving = false
                    if saved { dismiss() } else { saveError = session.issue ?? "修改尚未保存，请重试。" }
                } }
                    .buttonStyle(.borderedProminent).disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 540)
        .onChange(of: editorIsDirty) { _, dirty in session.setEditorDirty(note.id, dirty) }
        .onDisappear { session.setEditorDirty(note.id, false) }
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
    @State private var statuses: [UUID: KnowledgeEvidenceStatus] = [:]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("核对依据").font(.title2.bold()); Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.cancelAction) }
            Text("下面是原始资料与会议发言；秘书的解读保留在原建议中。").font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(selection.knowledge) { passage in
                        VStack(alignment: .leading, spacing: 8) {
                            Label("\(passage.title) · v\(passage.version) · \(passage.page.map { "第 \($0) 页" } ?? "第 \(passage.paragraph) 段")", systemImage: "doc.text")
                                .font(.headline)
                            if let status = statuses[passage.id], status != .current {
                                Text(status == .removed ? "资料已移除，以下为当时引用的原文。" : status == .superseded ? "资料已更新，以下为当时引用的版本。" : "来源暂不可读取，以下为生成时保留的引用。")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            let excerpt = EvidenceExcerpt.make(source: passage.text, focus: selection.focusText)
                            Text(excerpt.isExactMatch ? "支持原文 · 加粗部分为逐字匹配" : "完整原文 · 未找到逐字匹配")
                                .font(.caption2).foregroundStyle(excerpt.isExactMatch ? .teal : .secondary)
                            EvidenceTextView(source: passage.text, focus: selection.focusText)
                                .textSelection(.enabled)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.teal.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            if !excerpt.isExactMatch {
                                Text("未找到逐字匹配，以上为完整原文，请核对秘书解读。")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(selection.utteranceIDs, id: \.self) { id in
                        let evidence = record.speechEvidence(for: id, textAtGeneration: selection.sourceTexts[id])
                        if let utterance = evidence.utterance {
                            if evidence.status != .current {
                                Text("转录已修订，以下保留当时的原话与语音范围。").font(.caption).foregroundStyle(.orange)
                            }
                            let sourceText = selection.sourceTexts[id] ?? utterance.text
                            let excerpt = EvidenceExcerpt.make(source: sourceText, focus: selection.focusText)
                            Text(excerpt.isExactMatch ? "支持原话 · 加粗部分为逐字匹配" : "完整原话 · 未找到逐字匹配")
                                .font(.caption2).foregroundStyle(excerpt.isExactMatch ? .teal : .secondary)
                            EvidenceTextView(source: sourceText, focus: selection.focusText)
                                .textSelection(.enabled)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.teal.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            SpeechSnippetRow(session: session, utterance: utterance, meetingID: record.id, allowsAssociation: evidence.status == .current)
                        } else {
                            Text("这段原话暂不可读取，请返回会议核对记录。").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    if selection.knowledge.isEmpty && selection.utteranceIDs.isEmpty { Text("这条内容没有可用依据，请重新检索或补充资料。").foregroundStyle(.secondary) }
                }
            }
        }.padding(24).frame(width: 700, height: 570)
        .task {
            for passage in selection.knowledge { statuses[passage.id] = await session.resolveEvidence(passage.id)?.status ?? .missing }
        }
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
                + Text(excerpt.match).bold()
                + Text(excerpt.suffix)
            } else {
                Text(excerpt.match)
            }
        }
    }
}
