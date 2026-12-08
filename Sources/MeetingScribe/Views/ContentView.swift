import SwiftUI
import MeetingScribeCore

private enum WorkspaceSection: String, CaseIterable {
    case current = "当前会议", history = "会议记录", knowledge = "知识库"
    var icon: String {
        switch self {
        case .current: "waveform"
        case .history: "clock.arrow.circlepath"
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

private enum MeetingTheme {
    static let graphite = Color(red: 0.12, green: 0.16, blue: 0.18)
    static let paper = Color(red: 0.982, green: 0.970, blue: 0.966)
    static let teal = Color(red: 0.02, green: 0.43, blue: 0.38)
}

struct ContentView: View {
    @ObservedObject var session: MeetingSession
    @State private var section: WorkspaceSection = .current
    @State private var showingSettings = false
    @State private var showingTrash = false
    @State private var historyPeriod = 0
    @State private var companionEvent = UUID()
    @State private var companionActivity: SecretaryActivity?
    @State private var showingAssistantControls = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.meetingMode) private var modeRaw = MeetingMode.online.rawValue
    @AppStorage(SettingsKey.transcriptionProvider) private var transcriptionProviderRaw = TranscriptionProvider.online.rawValue
    @AppStorage(SettingsKey.summaryProvider) private var summaryProviderRaw = SummaryProvider.siliconFlow.rawValue

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if session.isPreparingToQuit {
                HStack(spacing: 9) { ProgressView().controlSize(.small); Text("正在停止采集并保存，完成后退出…").font(.callout); Spacer() }
                    .padding(12).background(.teal.opacity(0.07))
            }
            if session.lastSpeakerUndo != nil {
                HStack { Text("说话人身份已更新").font(.caption); Spacer(); Button("撤销关联") { Task { await session.undoSpeakerAssociation() } }.font(.caption).buttonStyle(.link) }.padding(10).background(.teal.opacity(0.07))
            }
            if let issue = session.issue {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.circle")
                    Text(issue).textSelection(.enabled)
                    Spacer()
                    Button("关闭提示") { session.dismissIssue() }.buttonStyle(.plain)
                }
                .font(.callout).padding(12)
                .background(Color.orange.opacity(0.12))
            }
            if session.hasSaveFailure {
                HStack(spacing: 12) {
                    Label("有内容尚未保存", systemImage: "externaldrive.badge.exclamationmark")
                    Text("内容仍保留在当前应用中，请检查存储后重试。").foregroundStyle(.secondary)
                    Spacer()
                    if session.isRetryingSave { ProgressView().controlSize(.small) }
                    Button("重试保存") { Task { await session.retrySaving() } }.disabled(session.isRetryingSave)
                }.font(.callout).padding(12).background(.orange.opacity(0.1))
            }
            if session.playingClip != nil {
                TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.2, paused: !session.isPlaying)) { _ in
                    HStack(spacing: 12) {
                        Label(session.currentPlaybackCaption, systemImage: "waveform")
                        Text("\(formatTime(session.playbackTime)) / \(formatTime(session.playbackDuration))").monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button(session.isPlaying ? "暂停回听" : "继续回听", systemImage: session.isPlaying ? "pause.fill" : "play.fill") { session.toggleCurrentPlayback() }
                        Button("停止回听", systemImage: "stop.fill") { session.stopPlayback() }
                    }.font(.caption).buttonStyle(.borderless).padding(.horizontal, 20).padding(.vertical, 9)
                }.background(MeetingTheme.teal.opacity(0.06))
            }
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    sidebar
                    switch section {
                    case .current:
                        HStack(spacing: 0) {
                            currentWorkspace.frame(maxWidth: .infinity, maxHeight: .infinity)
                            Divider()
                            let contentWidth = max(0, geometry.size.width - 200)
                            assistantPane.frame(width: min(520, max(400, contentWidth * 0.40)))
                        }
                    case .history: historyWorkspace
                    case .knowledge: KnowledgeWorkspace(session: session)
                    }
                }
            }
        }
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
            await session.refreshHistory()
            await session.refreshKnowledge()
            await session.loadDataManagement()
            await session.refreshContacts()
            session.refreshAudioInputs()
        }
        .onChange(of: session.mode) { _, mode in modeRaw = mode.rawValue }
        .onChange(of: section) { _, _ in showingAssistantControls = false }
        .onChange(of: session.systemAudioEnabled) { _, enabled in
            UserDefaults.standard.set(enabled, forKey: SettingsKey.captureSystemAudio)
        }
        .onChange(of: session.selectedDocumentIDs) { _, _ in Task { await session.knowledgeScopeChanged() } }
        .onChange(of: session.selectedKnowledgeProjectIDs) { _, _ in Task { await session.knowledgeScopeChanged() } }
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

    private var topBar: some View {
        HStack(spacing: 10) {
            WindowControls().frame(width: 52, height: 20).padding(.trailing, 10)
            SecretaryImage().frame(width: 28, height: 26).scaleEffect(1.2)
            Text("Meeting Scribe").font(.system(size: 17, weight: .semibold))
            Text("/ ").foregroundStyle(.white.opacity(0.3)).padding(.leading, 8)
            Text(section.rawValue).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
            Spacer()
            if session.isRecording {
                Label(session.isFinishing ? "正在收尾" : "正在记录", systemImage: "record.circle")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color(red: 0.62, green: 0.88, blue: 0.81))
            }
            Button { showingSettings = true } label: { Image(systemName: "slider.horizontal.3").padding(8) }
                .buttonStyle(.plain).accessibilityLabel("打开设置")
                .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .foregroundStyle(.white)
        .background(MeetingTheme.graphite)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(WorkspaceSection.allCases, id: \.self) { item in
                Button { section = item } label: {
                    Label(item.rawValue, systemImage: item.icon)
                        .font(.system(size: 14, weight: section == item ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 13).padding(.vertical, 12)
                        .background(section == item ? Color.teal.opacity(0.32) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityValue(section == item ? "已选中" : "")
                .keyboardShortcut(item.keyboardShortcut, modifiers: .command)
            }
            Divider().overlay(.white.opacity(0.12)).padding(.vertical, 15)
            Text("最近的会议").font(.caption).foregroundStyle(.white.opacity(0.45)).padding(.horizontal, 12)
            ForEach(Array(session.history.prefix(3))) { record in
                Button {
                    section = .history
                    Task { await session.openMeeting(record.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(record.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "准备未完成")
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
            Spacer()
            Button {
                session.newMeeting()
                section = .current
            } label: {
                Label("新建会议", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.bordered).disabled(session.isRecording || session.isPreparing)
            .tint(Color(red: 0.62, green: 0.88, blue: 0.81))
            .keyboardShortcut("n", modifiers: .command)
            Divider().overlay(.white.opacity(0.12)).padding(.vertical, 10)
            Button { showingSettings = true } label: { Label("设置", systemImage: "gearshape").padding(10) }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.top, 22).padding(.bottom, 16)
        .frame(width: 200)
        .foregroundStyle(.white.opacity(0.9))
        .background(MeetingTheme.graphite)
    }

    @ViewBuilder private var currentWorkspace: some View {
        if let record = session.record, [.recording, .finishing, .review, .archived].contains(record.phase) {
            VStack(alignment: .leading, spacing: 0) {
                meetingHeader(record)
                if let warning = record.failureMessage {
                    Text(RecordingFailureMessage.userFacing(warning)).font(.caption).foregroundStyle(.orange).padding(.horizontal, 24).padding(.bottom, 10)
                }
                if record.phase == .recording {
                    AudioLevelStrip(state: session.audioLevels,
                                    showSystem: record.mode == .online && (record.recordingSettings?.systemAudioEnabled ?? session.systemAudioEnabled))
                        .padding(.horizontal, 24).padding(.bottom, 12)
                }
                SourceIssuesView(session: session, record: record).padding(.horizontal, 24)
                if record.audioRemovedAt != nil {
                    Label("录音已清理，文字和纪要仍保留。", systemImage: "waveform.slash")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 24).padding(.bottom, 10)
                }
                Divider().padding(.horizontal, 24)
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(session.isRecording ? "实时纪要" : "会议纪要").font(.system(size: 20, weight: .semibold))
                        if session.autonomousMinutesEnabled && session.isRecording {
                            Label(session.isSummarizing ? "自主整理中" : "自主整理已开启", systemImage: "circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MeetingTheme.teal)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(MeetingTheme.teal.opacity(0.09), in: Capsule())
                        }
                        if session.isSummarizing {
                            ProgressView().controlSize(.small)
                        } else if let updatedAt = session.assistantState.updatedAt {
                            Label("更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))", systemImage: "clock")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("实时纪要最近更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))")
                        }
                        Spacer()
                        Button("重新整理") { session.generateSummary() }
                            .disabled(session.segments.isEmpty || session.isSummarizing)
                    }
                    if session.assistantState.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Label("讨论重点会在这里持续整理", systemImage: "text.alignleft")
                                .font(.system(size: 14, weight: .medium))
                            Text(session.isRecording ? "保留共识、待办和未决问题，随时回到原话核对。" : "会议文字与逐段原音已保存，可继续审阅。")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        MinutesPane(session: session, record: record, state: session.assistantState).frame(maxHeight: 230)
                    }
                }.padding(24)
                Divider().padding(.horizontal, 24)
                HStack(spacing: 10) {
                    Text(session.isRecording ? "实时转录" : "逐字稿").font(.system(size: 19, weight: .semibold))
                    Label("逐段回听", systemImage: "headphones").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(record.utterances.count) 段").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 10)
                if record.utterances.isEmpty && session.streamingDrafts.isEmpty {
                    ContentUnavailableView(
                        session.isRecording ? "等待转录" : "暂无转录",
                        systemImage: "waveform",
                        description: Text(session.isRecording ? "识别到的发言会逐段出现在这里。" : "这场会议没有已保存的发言文本。")
                    )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TranscriptPane(session: session, record: record).padding(.horizontal, 14)
                }
            }
        } else {
            preparation
        }
    }

    private var preparation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("准备好，我来帮你记。").font(.system(size: 27, weight: .semibold))
                    Text("你专注讨论，我帮你留下记录与需要跟进的事。")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }.padding(.bottom, 10)
                VStack(alignment: .leading, spacing: 11) {
                    sectionLabel("会议名称", icon: "calendar")
                    TextField("给会议起个名字", text: $session.title).textFieldStyle(.roundedBorder).controlSize(.large).disabled(session.isPreparing)
                }
                VStack(alignment: .leading, spacing: 11) {
                    sectionLabel("会议类型", icon: "person.2")
                    Picker("会议类型", selection: $session.mode) {
                        ForEach(MeetingMode.allCases) { mode in Text(mode.displayName).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden().disabled(session.isPreparing)
                }
                VStack(alignment: .leading, spacing: 14) {
                    sectionLabel("录制音源", icon: "mic")
                    AudioInputPicker(session: session)
                    HStack {
                        AudioLevelStrip(state: session.audioLevels, showSystem: false)
                        Spacer()
                        Button(session.isTestingAudio ? "停止检查" : "检查麦克风") {
                            if session.isTestingAudio { session.stopAudioTest() } else { session.checkMicrophone() }
                        }.font(.caption).disabled(session.isPreparing)
                    }
                    if session.isTestingAudio { Text("只检查输入电平，10 秒后自动停止；不保存音频。") .font(.caption).foregroundStyle(.secondary) }
                    if session.mode == .online {
                        Toggle("同时记录系统声音", isOn: $session.systemAudioEnabled).toggleStyle(.switch).disabled(session.isPreparing)
                        Text(session.systemAudioEnabled ? "记录你的发言和线上会议声音。" : "本次仅记录麦克风，你可以随时在下次会议前调整。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("开始时会由 macOS 请求所需的录音权限。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionLabel("辅助服务", icon: "sparkle")
                        Spacer()
                        Button("调整") { showingSettings = true }.buttonStyle(.link).disabled(session.isPreparing)
                    }
                    Text("转录服务 · \(TranscriptionProvider.active(for: transcriptionProviderRaw).displayName)")
                        .font(.system(size: 14))
                    Text("纪要与问答 · \(summaryProvider.displayName)").font(.system(size: 14))
                    if summaryProvider.needsAPIKey {
                        Text("录制音频片段会发往转录服务。纪要与问答会向辅助服务发送相关会议文字和已选资料片段。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("自主整理实时纪要", isOn: $session.autonomousMinutesEnabled).toggleStyle(.checkbox).disabled(session.isPreparing)
                    Toggle("识别会议问题并准备回答", isOn: $session.automaticQuestionsEnabled).toggleStyle(.checkbox).disabled(session.isPreparing)
                    Toggle("提醒与建议追问", isOn: $session.remindersEnabled).toggleStyle(.checkbox).disabled(session.isPreparing)
                    Button("参考资料 · 已选 \(session.selectedKnowledgeDocumentCount) 份") { showingAssistantControls = false; section = .knowledge }.buttonStyle(.link).disabled(session.isPreparing)
                    Picker("归档项目", selection: $session.selectedProjectID) {
                        Text("不关联项目").tag(nil as UUID?)
                        ForEach(session.knowledgeProjects) { project in Text(project.name).tag(Optional(project.id)) }
                    }.disabled(session.isPreparing)
                }
            }
            .padding(32)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    if session.isPreparing {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.status).font(.callout).foregroundStyle(.secondary)
                            Text(session.preparationStageDetail)
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("取消准备") { session.cancelPreparation() }.buttonStyle(.bordered)
                    } else {
                        Text("音频与记录保存在本机").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("开始会议", systemImage: "record.circle") { session.start() }
                            .buttonStyle(.borderedProminent).controlSize(.large).disabled(!session.canStart)
                            .keyboardShortcut("r", modifiers: .command)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 12)
            }
            .background(MeetingTheme.paper)
        }
    }

    private func meetingHeader(_ record: MeetingRecord) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(record.title).font(.system(size: 23, weight: .semibold))
                Text(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "")
                    .font(.caption).foregroundStyle(.secondary)
                if let settings = record.recordingSettings {
                    Text(settingsSummary(settings, mode: record.mode))
                        .font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel("本次会议所用设置：\(settingsSummary(settings, mode: record.mode))")
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    meetingStatusBadge(record)
                    if session.isRecording, let startedAt = record.startedAt {
                        TimelineView(.animation(minimumInterval: 1, paused: record.endedAt != nil)) { timeline in
                            let elapsed = max(0, (record.endedAt ?? timeline.date).timeIntervalSince(startedAt))
                            Text(formatTime(elapsed))
                                .font(.caption.monospacedDigit())
                                .accessibilityLabel("录制时长")
                                .accessibilityValue(formatTime(elapsed))
                        }
                    }
                }
                Text(session.status).font(.caption).foregroundStyle(.secondary)
                if session.isRecording {
                    Button(session.isFinishing ? "正在收尾…" : "停止录制", systemImage: "stop.fill") { session.stop() }
                        .buttonStyle(.bordered).disabled(session.isFinishing).keyboardShortcut("s", modifiers: .command)
                } else if record.phase == .review {
                    Picker("归档项目", selection: $session.selectedProjectID) {
                        Text("不关联项目").tag(nil as UUID?)
                        ForEach(session.knowledgeProjects) { project in Text(project.name).tag(Optional(project.id)) }
                    }.frame(maxWidth: 200)
                    Button("保存归档", systemImage: "checkmark") { Task { await session.archiveMeeting(record.id) } }
                        .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                }
                if [.review, .archived].contains(record.phase) { ArchiveActions(session: session, record: record) }
            }
        }.padding(24)
    }

    private func meetingStatusBadge(_ record: MeetingRecord) -> some View {
        let title: String
        let color: Color
        let icon: String
        switch record.phase {
        case .recording:
            title = "正在记录"; color = .red; icon = "record.circle.fill"
        case .finishing:
            title = "正在收尾"; color = .orange; icon = "clock.fill"
        case .review:
            title = "待审阅"; color = .orange; icon = "doc.text.magnifyingglass"
        case .archived:
            title = "已归档"; color = MeetingTheme.teal; icon = "checkmark.circle.fill"
        default:
            title = "准备中"; color = .secondary; icon = "circle.dashed"
        }
        return Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(0.10), in: Capsule())
            .accessibilityLabel("会议状态：\(title)")
    }

    private var assistantPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("我的秘书", systemImage: "sparkle")
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.palette).foregroundStyle(.primary, .orange)
            HStack(spacing: 0) {
                SecretaryCompanion(activity: secretaryActivity, eventID: companionEvent)
                    .frame(width: 175, height: 124)
                Text(secretaryCaption)
                    .font(.system(size: 14, weight: .medium)).lineSpacing(5)
                Spacer(minLength: 0)
            }.padding(.horizontal, -12)
            AssistantFeed(session: session, showingControls: $showingAssistantControls) {
                showingAssistantControls = false
                section = .knowledge
            }.frame(maxHeight: .infinity)
        }
        .padding(22).frame(maxHeight: .infinity)
        .background(Color(red: 0.988, green: 0.978, blue: 0.974))
    }

    private var historyWorkspace: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("会议记录").font(.system(size: 23, weight: .semibold))
                TextField("搜索名称、转录、纪要或秘书问答", text: $session.historyQuery)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("搜索会议记录")
                Picker("时间", selection: $historyPeriod) {
                    Text("全部时间").tag(0); Text("最近 7 天").tag(7); Text("最近 30 天").tag(30)
                }.onChange(of: historyPeriod) { _, days in
                    session.historySince = days == 0 ? nil : Calendar.current.date(byAdding: .day, value: -days, to: Date())
                    Task { await session.refreshHistory() }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(session.history) { record in
                            Button { Task { await session.openMeeting(record.id) } } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(record.title).font(.system(size: 14, weight: .medium))
                                    Text(record.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "准备未完成").font(.caption).foregroundStyle(.secondary)
                                    if [.recording, .finishing, .loading].contains(record.phase) { Text("录制中或尚未收尾").font(.caption).foregroundStyle(.orange) }
                                }
                                .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                                .background(session.openedRecord?.id == record.id ? Color.teal.opacity(0.08) : Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 11))
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("会议回收站", systemImage: "trash") { showingTrash = true }.buttonStyle(.link)
            }
            .padding(24).frame(width: 285)
            Divider()
            if let record = session.openedRecord {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(record.title).font(.system(size: 25, weight: .semibold))
                            Text(record.startedAt?.formatted(date: .complete, time: .shortened) ?? "准备未完成").font(.caption).foregroundStyle(.secondary)
                            if let settings = record.recordingSettings {
                                Text(settingsSummary(settings, mode: record.mode))
                                    .font(.caption2).foregroundStyle(.secondary)
                                    .accessibilityLabel("本次会议所用设置：\(settingsSummary(settings, mode: record.mode))")
                            }
                        }
                        Spacer()
                        if [.review, .archived].contains(record.phase) {
                            Button("在工作区审阅") { Task { if await session.reviewMeeting(record.id) { section = .current } } }.disabled(session.isRecording || session.isPreparing)
                        }
                        if [.review, .archived].contains(record.phase) { ArchiveActions(session: session, record: record) }
                        if record.phase == .review {
                            Button("保存归档") { Task { await session.archiveMeeting(record.id) } }.buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                        } else if record.phase == .archived {
                            Label("已归档", systemImage: "checkmark.circle").foregroundStyle(MeetingTheme.teal)
                        }
                    }
                    if [.recording, .loading, .finishing].contains(record.phase), record.id != session.record?.id || !session.isRecording {
                        HStack {
                            Text("这场会议尚未正常结束，可恢复已保存的内容。").font(.callout)
                            Spacer()
                            Button("恢复记录") { Task { await session.recoverOpenedMeeting() } }
                        }.padding(14).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let warning = record.failureMessage { Text(RecordingFailureMessage.userFacing(warning)).font(.caption).foregroundStyle(.orange) }
                    SourceIssuesView(session: session, record: record)
                    if record.audioRemovedAt != nil { Label("录音已清理，文字和纪要仍保留。", systemImage: "waveform.slash").font(.caption).foregroundStyle(.secondary) }
                    if !session.openedAssistantState.notes.isEmpty {
                        Text("会议纪要").font(.system(size: 18, weight: .semibold))
                        MinutesPane(session: session, record: record, state: session.openedAssistantState).frame(maxHeight: 240)
                    }
                    if !session.openedAssistantState.conversation.isEmpty || !session.openedAssistantState.assistance.isEmpty {
                        Text("秘书问答与建议").font(.system(size: 18, weight: .semibold))
                        ArchivedAssistantSummary(session: session, record: record, state: session.openedAssistantState)
                    }
                    HStack {
                        Text("逐字稿与录音").font(.system(size: 18, weight: .semibold))
                        Spacer()
                        Text("\(record.utterances.count) 段发言").font(.caption).foregroundStyle(.secondary)
                    }
                    TranscriptPane(session: session, record: record, autoFollow: false, assistantState: session.openedAssistantState)
                }.padding(26)
            } else {
                ContentUnavailableView("选择一场会议", systemImage: "clock", description: Text("记录、身份和逐段原音都留在这里。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: session.historyQuery) { await session.refreshHistory() }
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
        case .listening: return "我在听，也在帮你记。"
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

    private var summaryProvider: SummaryProvider {
        SummaryProvider.active(for: summaryProviderRaw)
    }

    private func settingsSummary(_ settings: MeetingRecordingSettings, mode: MeetingScribeCore.MeetingMode) -> String {
        let modeName = mode == .online ? "线上" : "线下"
        let audio = settings.systemAudioEnabled ? "麦克风 + 系统音" : "麦克风"
        let assistant = [settings.assistantProvider.map { SummaryProvider.active(for: $0).displayName }, settings.assistantModel].compactMap { $0 }.joined(separator: " / ")
        let assistantPart = assistant.isEmpty ? "辅助设置未记录" : "辅助 " + assistant
        let transcription = TranscriptionProvider.active(for: settings.transcriptionProvider)
        return modeName + " · " + audio + " · 转录 " + transcription.displayName + " / " + settings.transcriptionModel + " · " + assistantPart
    }

    private func sectionLabel(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.system(size: 14, weight: .semibold))
    }
}
