import SwiftUI
import MeetingScribeCore

struct HistoryWorkspace: View {
    @ObservedObject var session: MeetingSession
    @Binding var historyPeriod: Int
    @Binding var showingTrash: Bool
    var onReviewInWorkspace: () -> Void

    @EnvironmentObject private var drawer: WorkspaceDrawerController
    @State private var selectedTab = 0
    @State private var archiveProjectID: UUID?
    @State private var addToKnowledgeOnArchive = false
    @State private var highlightedUtteranceID: UUID?
    @State private var editingDueNoteID: UUID?
    @State private var dueDraft = ""
    @State private var exportedAlert = false
    @State private var exportFailure: String?
    @State private var addedToKnowledgeAlert = false

    var body: some View {
        HStack(spacing: 0) {
            listColumn
                .frame(width: 248)
            Divider()
            if let record = session.openedRecord {
                detailWorkspace(record)
            } else {
                ContentUnavailableView(
                    "选择一场会议",
                    systemImage: "clock",
                    description: Text("记录、身份和逐段原音都留在这里。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(MeetingTheme.paper)
        .task(id: session.historyQuery) {
            if !session.historyQuery.isEmpty {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
            }
            await session.refreshHistory()
        }
        .onAppear {
            archiveProjectID = session.openedRecord?.projectID
        }
        .onChange(of: session.openedRecord?.id) { _, _ in
            archiveProjectID = session.openedRecord?.projectID
            addToKnowledgeOnArchive = false
            highlightedUtteranceID = nil
            selectedTab = 0
        }
        .alert("已导出", isPresented: $exportedAlert) { Button("完成", role: .cancel) {} }
        .alert("导出失败", isPresented: Binding(get: { exportFailure != nil }, set: { if !$0 { exportFailure = nil } })) {
            Button("完成", role: .cancel) {}
        } message: {
            Text(exportFailure ?? "无法写入导出文件，请检查目标位置后重试。")
        }
        .alert("已收录确认过的纪要", isPresented: $addedToKnowledgeAlert) { Button("完成", role: .cancel) {} }
    }

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("会议记录")
                .font(.system(size: 21, weight: .semibold))

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索会议", text: $session.historyQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .accessibilityLabel("搜索会议记录")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(MeetingTheme.cardBorder, lineWidth: 1))

            Picker("时间", selection: $historyPeriod) {
                Text("全部时间").tag(0)
                Text("最近 7 天").tag(7)
                Text("最近 30 天").tag(30)
            }
            .onChange(of: historyPeriod) { _, days in
                session.historySince = days == 0 ? nil : Calendar.current.date(byAdding: .day, value: -days, to: Date())
                Task { await session.refreshHistory() }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(session.history) { record in
                        let selected = session.openedRecord?.id == record.id
                        Button {
                            Task { await session.openMeeting(record.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(record.title)
                                    .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                                Text(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "准备未完成")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if [.recording, .finishing, .loading].contains(record.phase) {
                                    Text("录制中或尚未收尾")
                                        .font(.caption2)
                                        .foregroundStyle(MeetingTheme.apricot)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? MeetingTheme.tealTint : MeetingTheme.cardBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(selected ? MeetingTheme.teal.opacity(0.28) : MeetingTheme.cardBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)

            Button {
                showingTrash = true
            } label: {
                Label("会议回收站", systemImage: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
    }

    private func detailWorkspace(_ record: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar(record)
                .padding(.horizontal, 26)
                .padding(.top, 22)
                .padding(.bottom, 14)

            tabStrip(record)
                .padding(.horizontal, 26)

            Divider()

            switch selectedTab {
            case 0:
                HStack(spacing: 0) {
                    summaryTabContent(record)
                    if [.review, .archived].contains(record.phase) {
                        Divider()
                        reviewSidebar(record)
                            .frame(width: 294)
                    }
                }
            case 1:
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("逐字稿与录音")
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Text("\(record.utterances.count) 段发言")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 16)

                    if record.utterances.isEmpty {
                        ContentUnavailableView("暂无发言记录", systemImage: "waveform")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        TranscriptPane(
                            session: session,
                            record: record,
                            autoFollow: false,
                            assistantState: session.openedAssistantState,
                            highlightedUtteranceID: highlightedUtteranceID
                        )
                        .padding(.horizontal, 16)
                    }
                }
            default:
                revisionLogTab(record)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func headerBar(_ record: MeetingRecord) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(record.title)
                    .font(.system(size: 25, weight: .semibold))

                HStack(spacing: 10) {
                    Label(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "准备未完成", systemImage: "calendar")
                    Text("·")
                    Label(durationLabel(for: record), systemImage: "clock")
                    Text("·")
                    Label("\(uniqueSpeakerCount(for: record)) 位发言人", systemImage: "person.2")
                    Text(record.phase == .archived ? "已归档" : record.phase == .review ? "录音已结束" : "未完成")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.05), in: Capsule())
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                if [.review, .archived].contains(record.phase) {
                    Menu {
                        Button {
                            export(record: record, format: .markdown)
                        } label: {
                            Label("Markdown", systemImage: "doc.plaintext")
                        }
                        Button {
                            export(record: record, format: .pdf)
                        } label: {
                            Label("PDF", systemImage: "doc.richtext")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.up")
                            Text("导出")
                            Image(systemName: "chevron.down").font(.system(size: 10))
                        }
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Button("在工作区审阅") {
                        Task {
                            if await session.reviewMeeting(record.id) {
                                onReviewInWorkspace()
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isRecording || session.isPreparing)

                    ArchiveActions(session: session, record: record)
                }

                if record.phase == .review {
                    Button {
                        Task {
                            await session.archiveMeeting(record.id, projectID: archiveProjectID)
                            if addToKnowledgeOnArchive {
                                addedToKnowledgeAlert = await session.addConfirmedMinutesToKnowledge(record.id)
                            }
                        }
                    } label: {
                        Label("保存归档", systemImage: "checkmark")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("s", modifiers: .command)
                } else if record.phase == .archived {
                    Label("已归档", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MeetingTheme.teal)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.tealTint, in: Capsule())
                }
            }
        }
    }

    private func tabStrip(_ record: MeetingRecord) -> some View {
        HStack(spacing: 24) {
            tabButton(index: 0, title: "会议总结", icon: "square.stack.3d.up")
            tabButton(index: 1, title: "逐字稿与录音（\(record.utterances.count)）", icon: "waveform")
            tabButton(index: 2, title: "修订记录", icon: "doc.text")
            Spacer()
        }
    }

    private func tabButton(index: Int, title: String, icon: String) -> some View {
        let active = selectedTab == index
        return Button {
            selectedTab = index
        } label: {
            VStack(spacing: 8) {
                Label(title, systemImage: icon)
                    .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? MeetingTheme.teal : .secondary)
                Rectangle()
                    .fill(active ? MeetingTheme.teal : Color.clear)
                    .frame(height: 2)
            }
        }
        .buttonStyle(.plain)
    }

    private func summaryTabContent(_ record: MeetingRecord) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if [.recording, .loading, .finishing].contains(record.phase),
                       record.id != session.record?.id || !session.isRecording {
                        HStack {
                            Text("这场会议尚未正常结束，可恢复已保存的内容。")
                                .font(.callout)
                            Spacer()
                            Button("恢复记录") { Task { await session.recoverOpenedMeeting() } }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(14)
                        .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 10))
                    }

                    if let warning = record.failureMessage {
                        Text(RecordingFailureMessage.userFacing(warning))
                            .font(.caption)
                            .foregroundStyle(MeetingTheme.apricot)
                    }

                    SourceIssuesView(session: session, record: record)

                    let backgroundText = record.background?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let goalsText = record.goals?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !backgroundText.isEmpty || !goalsText.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if !backgroundText.isEmpty {
                                meetingContextRow(title: "会议背景", icon: "text.alignleft", text: backgroundText)
                            }
                            if !goalsText.isEmpty {
                                meetingContextRow(title: "会议目标", icon: "target", text: goalsText)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                    }

                    if record.audioRemovedAt != nil {
                        Label("录音已清理，文字和纪要仍保留。", systemImage: "waveform.slash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    let decisions = session.openedAssistantState.notes.filter { $0.kind == .decision || $0.kind == .topic }
                    if !decisions.isEmpty {
                        summaryNotesCard(
                            title: "主要结论",
                            icon: "checkmark.circle",
                            accent: MeetingTheme.teal,
                            background: MeetingTheme.cardBackground,
                            notes: decisions,
                            record: record
                        )
                    }

                    let questions = session.openedAssistantState.notes.filter { $0.kind == .openQuestion }
                    if !questions.isEmpty {
                        summaryNotesCard(
                            title: "未决问题",
                            icon: "questionmark.circle",
                            accent: MeetingTheme.apricot,
                            background: MeetingTheme.apricotTint,
                            notes: questions,
                            record: record
                        )
                    }

                    let actions = session.openedAssistantState.notes.filter { $0.kind == .action }
                    if !actions.isEmpty {
                        actionItemsTable(actions, record: record)
                    }

                    if session.openedAssistantState.notes.isEmpty {
                        ContentUnavailableView(
                            "暂无整理好的会议纪要",
                            systemImage: "doc.text",
                            description: Text("可在“逐字稿与录音”查看原话，或点击“在工作区审阅”重新整理。")
                        )
                        .padding(.vertical, 24)
                    }

                    if !session.openedAssistantState.conversation.isEmpty || !session.openedAssistantState.assistance.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("秘书问答与建议")
                                .font(.system(size: 16, weight: .semibold))
                            ArchivedAssistantSummary(
                                session: session,
                                record: record,
                                state: session.openedAssistantState,
                                onLocateUtterance: { id in
                                    highlightedUtteranceID = id
                                    selectedTab = 1
                                }
                            )
                        }
                    }
                }
                .padding(24)
            }

            if record.audioRemovedAt == nil, !record.utterances.isEmpty {
                Divider()
                audioFooterBar(record)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func meetingContextRow(title: String, icon: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(MeetingTheme.teal)
            Text(text)
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summaryNotesCard(
        title: String,
        icon: String,
        accent: Color,
        background: Color,
        notes: [AssistantNote],
        record: MeetingRecord
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(accent)

            VStack(spacing: 8) {
                ForEach(notes) { note in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(accent)
                            .frame(width: 3, height: 20)
                        Text(note.text)
                            .font(.system(size: 14))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let firstID = note.utteranceIDs.first,
                           let speech = record.speechEvidence(for: firstID).utterance {
                            Button {
                                drawer.openEvidence(
                                    record: record,
                                    selection: EvidenceSelection(
                                        utteranceIDs: note.utteranceIDs,
                                        knowledge: [],
                                        sourceTexts: note.sourceTexts ?? [:],
                                        focusText: note.text
                                    ),
                                    onLocate: { id in
                                        highlightedUtteranceID = id
                                        selectedTab = 1
                                    }
                                )
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(MeetingTheme.teal)
                                    Text("查看原话 \(formatTime(speech.start))")
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 9.5))
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(MeetingTheme.cardBackground, in: Capsule())
                                .overlay(Capsule().stroke(MeetingTheme.cardBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
            }
        }
    }

    private func actionItemsTable(_ actions: [AssistantNote], record: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("行动项", systemImage: "doc.text")
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Spacer()
                    Text("负责人").frame(width: 96, alignment: .leading)
                    Text("截止时间").frame(width: 112, alignment: .leading)
                    Text("状态").frame(width: 66, alignment: .center)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.02))

                ForEach(actions) { note in
                    Divider().padding(.horizontal, 14)
                    actionTableRow(note, record: record)
                }
            }
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private func actionTableRow(_ note: AssistantNote, record: MeetingRecord) -> some View {
        let ownerName = record.speechEvidence(for: note.ownerUtteranceID).utterance?.speaker.name ?? "待确认"
        let dueText = (note.due?.isEmpty == false ? note.due : nil) ?? "待确认"
        let ownerChoices: [Utterance] = {
            var seen = Set<String>()
            let selected = record.speechEvidence(for: note.ownerUtteranceID).utterance.map { [$0] } ?? []
            return (selected + record.utterances).filter { seen.insert($0.speaker.id).inserted }
        }()

        return HStack(spacing: 12) {
            Button {
                Task {
                    _ = await session.saveNote(
                        note.id,
                        text: note.text,
                        owner: note.ownerUtteranceID,
                        due: note.due,
                        confirmed: note.isConfirmed,
                        completed: !note.isCompleted,
                        meetingID: record.id
                    )
                }
            } label: {
                Image(systemName: note.isCompleted ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundStyle(note.isCompleted ? MeetingTheme.teal : .secondary)
            }
            .buttonStyle(.plain)

            Text(note.text)
                .font(.system(size: 13.5, weight: .medium))
                .strikethrough(note.isCompleted)
                .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Button("待确认") {
                    Task {
                        _ = await session.saveNote(note.id, text: note.text, owner: nil, due: note.due, confirmed: note.isConfirmed, completed: note.isCompleted, meetingID: record.id)
                    }
                }
                ForEach(ownerChoices) { speech in
                    Button(speech.speaker.name) {
                        Task {
                            _ = await session.saveNote(note.id, text: note.text, owner: speech.id, due: note.due, confirmed: note.isConfirmed, completed: note.isCompleted, meetingID: record.id)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(ownerName).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(width: 96, alignment: .leading)
                .background(Color.black.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(MeetingTheme.cardBorder, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)

            Button {
                dueDraft = note.due ?? ""
                editingDueNoteID = note.id
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10))
                    Text(dueText).lineLimit(1)
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(width: 112, alignment: .leading)
                .background(Color.black.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(MeetingTheme.cardBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .popover(isPresented: Binding(get: { editingDueNoteID == note.id }, set: { if !$0 { editingDueNoteID = nil } })) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("设置截止时间").font(.headline)
                    TextField("例如：周四 / 12月15日", text: $dueDraft)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Button("清空") {
                            Task {
                                _ = await session.saveNote(note.id, text: note.text, owner: note.ownerUtteranceID, due: nil, confirmed: false, completed: note.isCompleted, meetingID: record.id)
                                editingDueNoteID = nil
                            }
                        }
                        Spacer()
                        Button("保存") {
                            let clean = dueDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task {
                                _ = await session.saveNote(note.id, text: note.text, owner: note.ownerUtteranceID, due: clean.isEmpty ? nil : clean, confirmed: !clean.isEmpty, completed: note.isCompleted, meetingID: record.id)
                                editingDueNoteID = nil
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14)
                .frame(width: 240)
            }

            Button {
                Task {
                    _ = await session.saveNote(
                        note.id,
                        text: note.text,
                        owner: note.ownerUtteranceID,
                        due: note.due,
                        confirmed: !note.isConfirmed,
                        completed: note.isCompleted,
                        meetingID: record.id
                    )
                }
            } label: {
                Text(note.isConfirmed ? "已确认" : "待确认")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(note.isConfirmed ? MeetingTheme.teal : MeetingTheme.apricot)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .frame(width: 66)
                    .background(note.isConfirmed ? MeetingTheme.tealTint : MeetingTheme.apricotTint, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func audioFooterBar(_ record: MeetingRecord) -> some View {
        let firstUtterance = record.utterances.first
        let total = durationSeconds(for: record)
        return HStack(spacing: 12) {
            Button {
                if let firstUtterance {
                    session.togglePlayback(firstUtterance, in: record.id)
                } else {
                    selectedTab = 1
                }
            } label: {
                Image(systemName: session.playingMeetingID == record.id && session.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(MeetingTheme.teal, in: Circle())
            }
            .buttonStyle(.plain)

            if let firstUtterance, let peaks = session.waveforms[SpeechClipKey(firstUtterance, in: record.id)] {
                WaveformBarsView(
                    peaks: peaks,
                    progress: session.playingMeetingID == record.id ? min(1, session.playbackTime / max(0.01, firstUtterance.end - firstUtterance.start)) : 0,
                    maxHeight: 20,
                    barWidth: 2.5,
                    spacing: 2.5
                )
            } else {
                SegmentedLevelMeter(level: 0.02, barCount: 28, height: 18, barWidth: 2.5, spacing: 2.5)
            }

            Spacer()

            Text("\(formatTime(session.playingMeetingID == record.id ? session.playbackTime : 0)) / \(formatTime(total))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                selectedTab = 1
            } label: {
                HStack(spacing: 4) {
                    Text("按发言片段回听")
                    Image(systemName: "chevron.right").font(.caption2)
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(MeetingTheme.teal)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(MeetingTheme.tealTint.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.teal.opacity(0.14), lineWidth: 1))
        .task(id: firstUtterance.map { SpeechClipKey($0, in: record.id) }) {
            if let firstUtterance {
                await session.loadWaveform(firstUtterance, in: record.id)
            }
        }
    }

    private func reviewSidebar(_ record: MeetingRecord) -> some View {
        let unknownSpeakers = Set(record.utterances.filter { $0.speaker.id == "unknown" || $0.speaker.id.hasPrefix("speaker-") }.map(\.speaker.id)).count
        let missingDueCount = session.openedAssistantState.notes.filter { $0.kind == .action && ($0.due ?? "").isEmpty }.count
        let openQuestionCount = session.openedAssistantState.notes.filter { $0.kind == .openQuestion }.count

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MeetingTheme.apricot)
                Text(record.phase == .archived ? "归档信息" : "归档前确认")
                    .font(.system(size: 19, weight: .semibold))
            }

            HStack(spacing: 12) {
                SecretaryCompanion(activity: .resting, width: 92, height: 70)
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.phase == .archived ? "已保存记录，可随时补充确认。" : "重点已整理，再确认几项就好。")
                        .font(.system(size: 13))
                        .lineSpacing(3)
                    StatusDotIndicator()
                }
            }

            VStack(spacing: 0) {
                reviewCheckRow(
                    ok: unknownSpeakers == 0,
                    text: unknownSpeakers == 0 ? "说话人关联已确认" : "\(unknownSpeakers) 位未关联说话人待确认"
                )
                Divider().padding(.horizontal, 14)
                reviewCheckRow(
                    ok: missingDueCount == 0,
                    warning: true,
                    text: missingDueCount == 0 ? "待办截止时间已完善" : "\(missingDueCount) 项截止时间待补充"
                )
                Divider().padding(.horizontal, 14)
                reviewCheckRow(
                    ok: true,
                    text: "\(openQuestionCount) 个未决问题已保留"
                )
            }
            .background(MeetingTheme.tealTint.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.teal.opacity(0.14), lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Label("归档到", systemImage: "square.stack.3d.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("归档项目", selection: $archiveProjectID) {
                    Text("不关联项目").tag(nil as UUID?)
                    ForEach(session.knowledgeProjects) { project in
                        Text(project.name).tag(Optional(project.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
            }

            if record.phase == .review {
                VStack(alignment: .leading, spacing: 5) {
                    Toggle("将已确认纪要加入知识库", isOn: $addToKnowledgeOnArchive)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 13.5, weight: .medium))
                    Text("仅保存确认后的纪要，不自动收录所有转录内容。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                }
            } else {
                Button {
                    Task {
                        addedToKnowledgeAlert = await session.addConfirmedMinutesToKnowledge(record.id)
                    }
                } label: {
                    Label("将已确认纪要加入知识库", systemImage: "square.stack.3d.up")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            Spacer()
        }
        .padding(22)
        .background(MeetingTheme.assistantSurface)
    }

    private func reviewCheckRow(ok: Bool, warning: Bool = false, text: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: ok ? "checkmark.circle" : (warning ? "exclamationmark.circle" : "circle.dashed"))
                .foregroundStyle(ok ? MeetingTheme.teal : MeetingTheme.apricot)
            Text(text)
                .font(.system(size: 13))
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func revisionLogTab(_ record: MeetingRecord) -> some View {
        let revisions: [(noteTitle: String, revision: NoteRevision)] = session.openedAssistantState.notes.flatMap { note in
            note.revisionHistory.map { (note.text, $0) }
        }.sorted { $0.revision.changedAt > $1.revision.changedAt }

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if revisions.isEmpty {
                    ContentUnavailableView(
                        "暂无修订记录",
                        systemImage: "doc.text",
                        description: Text("编辑或采用更新后的纪要修订历史会保留在这里。")
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(revisions, id: \.revision.id) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.revision.kind.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MeetingTheme.teal)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(MeetingTheme.tealTint, in: Capsule())
                                Spacer()
                                Text(item.revision.changedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text("修订前：\(item.revision.text)")
                                .font(.system(size: 13.5))
                                .textSelection(.enabled)
                            Text("当前内容：\(item.noteTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                    }
                }
            }
            .padding(24)
        }
    }

    private func durationSeconds(for record: MeetingRecord) -> TimeInterval {
        if let start = record.startedAt, let end = record.endedAt {
            return max(0, end.timeIntervalSince(start))
        }
        return record.utterances.map(\.end).max() ?? 0
    }

    private func durationLabel(for record: MeetingRecord) -> String {
        let seconds = Int(durationSeconds(for: record).rounded())
        if seconds < 60 { return "\(seconds) 秒" }
        return "\(max(1, seconds / 60)) 分钟"
    }

    private func uniqueSpeakerCount(for record: MeetingRecord) -> Int {
        Set(record.utterances.map(\.speaker.id)).count
    }

    private func export(record: MeetingRecord, format: MeetingExportFormat) {
        ArchiveExportHelper.export(
            record: record,
            format: format,
            session: session,
            onSuccess: { exportedAlert = true },
            onFailure: { exportFailure = $0 }
        )
    }
}
