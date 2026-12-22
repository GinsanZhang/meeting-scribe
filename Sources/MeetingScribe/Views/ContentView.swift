import SwiftUI
import MeetingScribeCore

private enum WorkspaceSection: String, CaseIterable {
    case current = "当前会议", history = "会议记录", knowledge = "知识库"

    var icon: String {
        switch self {
        case .current: "waveform"
        case .history: "doc.text"
        case .knowledge: "square.stack.3d.up"
        }
    }

    var keyboardShortcut: KeyEquivalent {
        switch self {
        case .current: "1"
        case .history: "2"
        case .knowledge: "3"
        }
    }
}

struct ContentView: View {
    @ObservedObject var session: MeetingSession
    @StateObject private var drawer = WorkspaceDrawerController()
    @State private var section: WorkspaceSection = .current
    @State private var showingSettings = false
    @State private var credentialRefreshID = UUID()
    @State private var showingTrash = false
    @State private var historyPeriod = 0
    @State private var companionEvent = UUID()
    @State private var companionActivity: SecretaryActivity?
    @State private var showingAssistantControls = false
    @State private var highlightedUtteranceID: UUID?
    @State private var scopeSyncTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.meetingMode) private var modeRaw = MeetingMode.online.rawValue

    private var hasActiveWorkspaceRecord: Bool {
        if let record = session.record {
            return [.recording, .finishing, .review, .archived].contains(record.phase)
        }
        return false
    }

    private var topBarContextTitle: String {
        switch section {
        case .current:
            if let record = session.record, hasActiveWorkspaceRecord {
                return record.title
            }
            return "准备会议"
        case .history:
            return session.openedRecord?.title ?? "会议记录"
        case .knowledge:
            return "知识库"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            statusBanners
            GeometryReader { geometry in
                let contentWidth = max(0, geometry.size.width - 188)
                HStack(spacing: 0) {
                    sidebar
                    ZStack(alignment: .trailing) {
                        Group {
                            switch section {
                            case .current:
                                if let record = session.record, hasActiveWorkspaceRecord {
                                    HStack(spacing: 0) {
                                        activeMeetingWorkspace(record)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        Divider()
                                        assistantPane
                                            .frame(width: min(500, max(380, contentWidth * 0.39)))
                                    }
                                } else {
                                    PreparationView(
                                        session: session,
                                        credentialRefreshID: credentialRefreshID,
                                        openKnowledge: { section = .knowledge },
                                        openSettings: { showingSettings = true }
                                    )
                                }
                            case .history:
                                HistoryWorkspace(
                                    session: session,
                                    historyPeriod: $historyPeriod,
                                    showingTrash: $showingTrash,
                                    onReviewInWorkspace: { section = .current }
                                )
                            case .knowledge:
                                KnowledgeWorkspace(session: session)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        WorkspaceDrawerOverlay(
                            controller: drawer,
                            session: session,
                            availableWidth: contentWidth
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .environmentObject(drawer)
        .frame(minWidth: 1160, minHeight: 760)
        .ignoresSafeArea(.container, edges: .top)
        .background(MeetingTheme.paper)
        .foregroundStyle(Color.primary)
        .tint(MeetingTheme.teal)
        .preferredColorScheme(.light)
        .sheet(isPresented: $showingSettings) { SettingsView(session: session) }
        .sheet(isPresented: $showingTrash) { MeetingTrashSheet(session: session) }
        .task {
            session.mode = MeetingMode(rawValue: modeRaw) ?? .online
            session.refreshAudioInputs()
            async let historyLoad: Void = session.refreshHistory()
            async let knowledgeLoad: Void = session.refreshKnowledge()
            async let dataLoad: Void = session.loadDataManagement()
            async let contactsLoad: Void = session.refreshContacts()
            _ = await (historyLoad, knowledgeLoad, dataLoad, contactsLoad)
        }
        .onChange(of: session.mode) { _, mode in modeRaw = mode.rawValue }
        .onChange(of: section) { _, _ in
            showingAssistantControls = false
            drawer.dismiss()
        }
        .onChange(of: session.record?.id) { _, _ in drawer.dismiss() }
        .onChange(of: showingSettings) { _, presented in
            if !presented { credentialRefreshID = UUID() }
        }
        .onChange(of: session.systemAudioEnabled) { _, enabled in
            UserDefaults.standard.set(enabled, forKey: SettingsKey.captureSystemAudio)
        }
        .onChange(of: session.selectedDocumentIDs) { _, _ in scheduleKnowledgeScopeSync() }
        .onChange(of: session.selectedKnowledgeProjectIDs) { _, _ in scheduleKnowledgeScopeSync() }
        .onChange(of: session.currentAssistantPreferences) { _, _ in Task { await session.assistantPreferencesChanged() } }
        .onChange(of: session.microphoneUID) { _, value in UserDefaults.standard.set(value, forKey: SettingsKey.microphoneUID) }
        .task(id: session.assistantState.assistance.last.map { "\($0.id.uuidString):\($0.status.rawValue)" }) {
            guard session.isRecording, let card = session.assistantState.assistance.last,
                  !card.isDismissed, card.status == .ready || card.status == .insufficientEvidence else { return }
            await signalCompanion(noticed: true, ready: card.status == .ready)
        }
        .task(id: session.assistantState.conversation.last?.status) {
            guard session.assistantState.conversation.last?.status == .ready else { return }
            await signalCompanion(noticed: false, ready: true)
        }
    }

    @ViewBuilder
    private var statusBanners: some View {
        if session.isPreparingToQuit {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text("正在停止采集并保存，完成后退出…").font(.callout)
                Spacer()
            }
            .padding(12)
            .background(MeetingTheme.tealTint)
        }
        if session.lastSpeakerUndo != nil {
            HStack {
                Text("说话人身份已更新").font(.caption)
                Spacer()
                Button("撤销关联") { Task { await session.undoSpeakerAssociation() } }
                    .font(.caption)
                    .buttonStyle(.link)
            }
            .padding(10)
            .background(MeetingTheme.tealTint)
        }
        if let issue = session.issue {
            HStack(spacing: 9) {
                Image(systemName: "exclamationmark.circle")
                Text(issue).textSelection(.enabled)
                Spacer()
                Button("关闭提示") { session.dismissIssue() }.buttonStyle(.plain)
            }
            .font(.callout)
            .padding(12)
            .background(Color.orange.opacity(0.12))
        }
        if session.hasSaveFailure {
            HStack(spacing: 12) {
                Label("有内容尚未保存", systemImage: "externaldrive.badge.exclamationmark")
                Text("内容仍保留在当前应用中，请检查存储后重试。").foregroundStyle(.secondary)
                Spacer()
                if session.isRetryingSave { ProgressView().controlSize(.small) }
                Button("重试保存") { Task { await session.retrySaving() } }.disabled(session.isRetryingSave)
            }
            .font(.callout)
            .padding(12)
            .background(.orange.opacity(0.1))
        }
        if session.playingClip != nil {
            TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.2, paused: !session.isPlaying)) { _ in
                HStack(spacing: 12) {
                    Label(session.currentPlaybackCaption, systemImage: "waveform")
                    Text("\(formatTime(session.playbackTime)) / \(formatTime(session.playbackDuration))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(session.isPlaying ? "暂停回听" : "继续回听", systemImage: session.isPlaying ? "pause.fill" : "play.fill") {
                        session.toggleCurrentPlayback()
                    }
                    Button("停止回听", systemImage: "stop.fill") { session.stopPlayback() }
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .background(MeetingTheme.tealTint.opacity(0.8))
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            WindowControls().frame(width: 52, height: 20).padding(.trailing, 8)
            SecretaryImage()
                .frame(width: 36, height: 30)
                .scaleEffect(1.55)
                .accessibilityHidden(true)
            Text("Meeting Scribe")
                .font(.system(size: 15, weight: .semibold))
            Text("|")
                .foregroundStyle(.white.opacity(0.28))
                .padding(.horizontal, 4)
            Text(topBarContextTitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
            Spacer()
            if session.isRecording {
                Label(session.isFinishing ? "正在收尾" : "正在记录", systemImage: "record.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 0.62, green: 0.88, blue: 0.81))
            }
            Button { showingSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13))
                    .padding(7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开设置")
            .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .foregroundStyle(.white)
        .background(MeetingTheme.graphite)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(WorkspaceSection.allCases, id: \.self) { item in
                let selected = section == item
                Button { section = item } label: {
                    Label(item.rawValue, systemImage: item.icon)
                        .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            selected ? Color(red: 0.125, green: 0.455, blue: 0.415) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                        // `.plain` buttons on macOS only hit-test drawn content; make the
                        // whole padded row clickable instead of just the icon/text.
                        .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityValue(selected ? "已选中" : "")
                .keyboardShortcut(item.keyboardShortcut, modifiers: .command)
            }

            Divider().overlay(.white.opacity(0.12)).padding(.vertical, 12)

            Text("最近的会议")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.48))
                .padding(.horizontal, 10)

            ForEach(Array(session.history.prefix(3))) { record in
                Button {
                    section = .history
                    Task { await session.openMeeting(record.id) }
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            Text(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "准备未完成")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.50))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        (section == .history && session.openedRecord?.id == record.id)
                            ? Color.white.opacity(0.08)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                session.newMeeting()
                section = .current
            } label: {
                Label("新建会议", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(session.isRecording || session.isPreparing)
            .keyboardShortcut("n", modifiers: .command)

            Divider().overlay(.white.opacity(0.12)).padding(.vertical, 8)

            Button { showingSettings = true } label: {
                Label("设置", systemImage: "gearshape")
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(width: 188)
        .foregroundStyle(.white.opacity(0.92))
        .background(MeetingTheme.graphite)
    }

    private func activeMeetingWorkspace(_ record: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            liveMeetingHeader(record)

            if let warning = record.failureMessage {
                Text(RecordingFailureMessage.userFacing(warning))
                    .font(.caption)
                    .foregroundStyle(MeetingTheme.apricot)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            SourceIssuesView(session: session, record: record)
                .padding(.horizontal, 24)

            if record.audioRemovedAt != nil {
                Label("录音已清理，文字和纪要仍保留。", systemImage: "waveform.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            VStack(alignment: .leading, spacing: 12) {
                if session.assistantState.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("讨论重点会在这里持续整理", systemImage: "text.alignleft")
                            .font(.system(size: 14, weight: .medium))
                        Text(session.isRecording ? "保留共识、待办和未决问题，随时回到原话核对。" : "会议文字与逐段原音已保存，可继续审阅。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                } else {
                    MinutesPane(
                        session: session,
                        record: record,
                        state: session.assistantState,
                        onLocateUtterance: { id in highlightedUtteranceID = id }
                    )
                    .frame(minHeight: 150, maxHeight: 290)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            Divider().padding(.horizontal, 24)

            HStack(spacing: 10) {
                Text(session.isRecording ? "实时转录" : "逐字稿")
                    .font(.system(size: 18, weight: .semibold))
                Label("逐段回听", systemImage: "headphones")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(record.utterances.count) 段")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 8)

            if record.utterances.isEmpty && session.streamingDrafts.isEmpty {
                ContentUnavailableView(
                    session.isRecording ? "等待转录" : "暂无转录",
                    systemImage: "waveform",
                    description: Text(session.isRecording ? "识别到的发言会逐段出现在这里。" : "这场会议没有已保存的发言文本。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TranscriptPane(
                    session: session,
                    record: record,
                    highlightedUtteranceID: highlightedUtteranceID
                )
                .padding(.horizontal, 16)
            }
        }
        .background(MeetingTheme.paper)
    }

    private func liveMeetingHeader(_ record: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text(session.isRecording ? "实时纪要" : "会议纪要")
                    .font(.system(size: 20, weight: .semibold))

                if session.autonomousMinutesEnabled && session.isRecording {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(MeetingTheme.teal)
                            .frame(width: 6, height: 6)
                        Text(session.isSummarizing ? "自主整理中" : "自主整理已开启")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(MeetingTheme.tealTint, in: Capsule())
                }

                if session.isSummarizing {
                    ProgressView().controlSize(.small)
                } else if let updatedAt = session.assistantState.updatedAt {
                    Text("|")
                        .foregroundStyle(.secondary.opacity(0.4))
                    Text("更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("实时纪要最近更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))")
                }

                Spacer()

                if session.isRecording {
                    recordingCapsule(record)
                } else {
                    meetingStatusBadge(record)
                }

                Button {
                    session.generateSummary()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .padding(7)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("重新整理纪要")
                .accessibilityLabel("重新整理")
                .disabled(session.segments.isEmpty || session.isSummarizing)
            }

            if !session.isRecording {
                HStack(spacing: 10) {
                    if let settings = record.recordingSettings {
                        Text(settingsSummary(settings, mode: record.mode))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("本次会议所用设置：\(settingsSummary(settings, mode: record.mode))")
                    }
                    Spacer()
                    if record.phase == .review {
                        Picker("归档项目", selection: $session.selectedProjectID) {
                            Text("不关联项目").tag(nil as UUID?)
                            ForEach(session.knowledgeProjects) { project in Text(project.name).tag(Optional(project.id)) }
                        }
                        .frame(maxWidth: 180)
                        Button("保存归档", systemImage: "checkmark") {
                            Task { await session.archiveMeeting(record.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                    }
                    if [.review, .archived].contains(record.phase) {
                        ArchiveActions(session: session, record: record)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private func recordingCapsule(_ record: MeetingRecord) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(session.isFinishing ? MeetingTheme.apricot : Color(red: 0.88, green: 0.25, blue: 0.22))
                .frame(width: 7, height: 7)
            Text(session.isFinishing ? "正在收尾" : "正在记录")
                .font(.system(size: 12, weight: .medium))
            if let startedAt = record.startedAt {
                TimelineView(.animation(minimumInterval: 1, paused: record.endedAt != nil)) { timeline in
                    let elapsed = max(0, (record.endedAt ?? timeline.date).timeIntervalSince(startedAt))
                    Text(formatTime(elapsed))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .accessibilityLabel("录制时长")
                        .accessibilityValue(formatTime(elapsed))
                }
            }
            LiveHeaderWaveform(state: session.audioLevels)
            Button {
                session.stop()
            } label: {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.88, green: 0.25, blue: 0.22))
                    .frame(width: 10, height: 10)
                    .padding(7)
                    .background(Color(red: 0.88, green: 0.25, blue: 0.22).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(red: 0.88, green: 0.25, blue: 0.22).opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(session.isFinishing)
            .accessibilityLabel(session.isFinishing ? "正在收尾" : "停止录制")
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
    }

    private func meetingStatusBadge(_ record: MeetingRecord) -> some View {
        let title: String
        let color: Color
        let icon: String
        switch record.phase {
        case .recording:
            title = "正在记录"; color = .red; icon = "record.circle.fill"
        case .finishing:
            title = "正在收尾"; color = MeetingTheme.apricot; icon = "clock.fill"
        case .review:
            title = "待审阅"; color = MeetingTheme.apricot; icon = "doc.text.magnifyingglass"
        case .archived:
            title = "已归档"; color = MeetingTheme.teal; icon = "checkmark.circle.fill"
        default:
            title = "准备中"; color = .secondary; icon = "circle.dashed"
        }
        return Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.10), in: Capsule())
            .accessibilityLabel("会议状态：\(title)")
    }

    private var assistantPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "sparkle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MeetingTheme.apricot)
                Text("我的秘书")
                    .font(.system(size: 21, weight: .semibold))
            }

            HStack(spacing: 10) {
                SecretaryCompanion(activity: secretaryActivity, eventID: companionEvent, width: 112, height: 82)
                VStack(alignment: .leading, spacing: 7) {
                    Text(secretaryCaption)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineSpacing(4)
                    StatusDotIndicator(active: secretaryActivity == .organizing || secretaryActivity == .listening)
                }
                Spacer(minLength: 0)
            }

            AssistantFeed(
                session: session,
                showingControls: $showingAssistantControls,
                openKnowledge: {
                    showingAssistantControls = false
                    section = .knowledge
                },
                onLocateUtterance: { id in
                    highlightedUtteranceID = id
                }
            )
            .frame(maxHeight: .infinity)
        }
        .padding(20)
        .frame(maxHeight: .infinity)
        .background(MeetingTheme.assistantSurface)
    }

    private func scheduleKnowledgeScopeSync() {
        scopeSyncTask?.cancel()
        scopeSyncTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await session.knowledgeScopeChanged()
        }
    }

    private var secretaryActivity: SecretaryActivity {
        if session.isSummarizing || session.isAsking || session.assistantState.assistance.contains(where: { $0.status == .preparing && !$0.isDismissed }) { return .organizing }
        if let companionActivity { return companionActivity }
        return session.isRecording ? .listening : .resting
    }

    private var secretaryCaption: String {
        if session.isPreparing { return "准备一下，马上开始。" }
        switch secretaryActivity {
        case .organizing: return "我在整理，稍等一下。"
        case .noticing: return "发现一个值得确认的问题。"
        case .ready: return "依据准备好了，可以先核对。"
        case .listening: return "我在跟进，重点会自动整理。"
        case .resting: return "我在这里，随时一起回顾。"
        }
    }

    private func signalCompanion(noticed: Bool, ready: Bool) async {
        let event = UUID()
        companionEvent = event
        do {
            if noticed {
                companionActivity = .noticing
                try await Task.sleep(for: .milliseconds(700))
            }
            guard companionEvent == event else { return }
            if ready {
                companionActivity = .ready
                try await Task.sleep(for: .milliseconds(1400))
            }
        } catch {}
        if companionEvent == event { companionActivity = nil }
    }

    private func settingsSummary(_ settings: MeetingRecordingSettings, mode: MeetingScribeCore.MeetingMode) -> String {
        let modeName = mode == .online ? "线上" : "线下"
        let audio = settings.systemAudioEnabled ? "麦克风 + 系统音" : "麦克风"
        let assistant = [settings.assistantProvider.map { SummaryProvider.active(for: $0).displayName }, settings.assistantModel].compactMap { $0 }.joined(separator: " / ")
        let assistantPart = assistant.isEmpty ? "辅助设置未记录" : "辅助 " + assistant
        let transcription = TranscriptionProvider.active(for: settings.transcriptionProvider)
        return modeName + " · " + audio + " · 转录 " + transcription.displayName + " / " + settings.transcriptionModel + " · " + assistantPart
    }
}

private struct LiveHeaderWaveform: View {
    @ObservedObject var state: AudioLevelState

    var body: some View {
        let level = max(state.levels[.microphone] ?? 0, state.levels[.system] ?? 0)
        SegmentedLevelMeter(level: level, barCount: 10, height: 15, barWidth: 2, spacing: 2)
    }
}
