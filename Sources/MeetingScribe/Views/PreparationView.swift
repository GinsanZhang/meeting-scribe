import SwiftUI
import MeetingScribeCore

struct PreparationView: View {
    @ObservedObject var session: MeetingSession
    var credentialRefreshID = UUID()
    var openKnowledge: () -> Void
    var openSettings: () -> Void

    @AppStorage(SettingsKey.transcriptionProvider) private var transcriptionProviderRaw = TranscriptionProvider.online.rawValue
    @AppStorage(SettingsKey.summaryProvider) private var summaryProviderRaw = SummaryProvider.siliconFlow.rawValue

    @State private var transcriptionKeyStatus: CredentialStatus = .unknown
    @State private var assistantKeyStatus: CredentialStatus = .unknown
    @State private var speakerNotesExpanded = false

    private var transcriptionProvider: TranscriptionProvider {
        TranscriptionProvider.active(for: transcriptionProviderRaw)
    }

    private var summaryProvider: SummaryProvider {
        SummaryProvider.active(for: summaryProviderRaw)
    }

    private var selectedDocuments: [KnowledgeDocument] {
        session.knowledgeDocuments.filter {
            $0.status == .ready &&
            (session.selectedDocumentIDs.contains($0.id) || $0.projectID.map { session.selectedKnowledgeProjectIDs.contains($0) } == true)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            leftForm
            Divider()
            rightSummaryPane
                .frame(width: 356)
        }
        .background(MeetingTheme.paper)
        .task(id: "\(transcriptionProviderRaw):\(summaryProviderRaw):\(credentialRefreshID)") {
            await refreshCredentialChecks()
        }
    }

    private var leftForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                heroHeader
                meetingNameRow
                meetingContextSection
                meetingModeRow
                audioSourcesSection
                knowledgeSection
                autonomousSection
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var heroHeader: some View {
        HStack(spacing: 18) {
            SecretaryCompanion(activity: .resting, width: 102, height: 78)
            VStack(alignment: .leading, spacing: 6) {
                Text("准备好，我来帮你记。")
                    .font(.system(size: 26, weight: .semibold))
                Text("选择音源和资料，开始后我会自动整理重点。")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.bottom, 4)
    }

    private var meetingNameRow: some View {
        HStack(spacing: 16) {
            Label("会议名称", systemImage: "calendar")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            TextField("给会议起个名字", text: $session.title)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                .disabled(session.isPreparing)
        }
    }

    private var meetingContextSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("会议背景与目标", systemImage: "text.alignleft")
                    .font(.system(size: 14, weight: .semibold))
                Text("可选 · 作为秘书理解会议的上下文")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                contextEditor(
                    title: "会议背景",
                    placeholder: "例如：参会人、项目/客户背景、此前进展或争议点…",
                    text: $session.meetingBackground
                )
                contextEditor(
                    title: "会议目标",
                    placeholder: "例如：确认交付时间与负责人，明确下一步验收安排…",
                    text: $session.meetingGoals
                )
                Text("秘书会结合背景与目标理解议题、跟进讨论并提示遗漏；背景仅作参考，不会当作已确认结论。建议简明填写，作为上下文过长时会截取首段。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }
            .padding(16)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private func contextEditor(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary.opacity(0.7))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: text)
                    .font(.system(size: 13.5))
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(minHeight: 58, maxHeight: 84)
                    .disabled(session.isPreparing)
            }
            .background(MeetingTheme.paper.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private var meetingModeRow: some View {
        HStack(spacing: 16) {
            Label("会议类型", systemImage: "person.2")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            HStack(spacing: 10) {
                modeOptionButton(mode: .online, icon: "laptopcomputer")
                modeOptionButton(mode: .inPerson, icon: "person.2")
            }
        }
    }

    private func modeOptionButton(mode: MeetingMode, icon: String) -> some View {
        let selected = session.mode == mode
        return Button {
            session.mode = mode
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                Text(mode.displayName)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                }
            }
            .foregroundStyle(selected ? MeetingTheme.teal : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(selected ? MeetingTheme.tealTint : MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? MeetingTheme.teal.opacity(0.45) : MeetingTheme.cardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(session.isPreparing)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var audioSourcesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("录制音源", systemImage: "mic")
                .font(.system(size: 14, weight: .semibold))
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Label("麦克风", systemImage: "mic")
                        .font(.system(size: 14))
                        .frame(width: 78, alignment: .leading)
                    AudioInputPicker(session: session)
                        .labelsHidden()
                        .frame(maxWidth: 210)
                    SegmentedLevelMeter(level: session.audioLevels.levels[.microphone] ?? 0)
                    Spacer(minLength: 8)
                    sourceStatusBadge(
                        ok: !session.availableInputs.isEmpty,
                        text: session.availableInputs.isEmpty ? "未检测到" : (session.isTestingAudio ? "检查中" : "已就绪")
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                if session.mode == .online {
                    Divider().padding(.horizontal, 16)
                    HStack(spacing: 12) {
                        Label("系统音", systemImage: "speaker.wave.2")
                            .font(.system(size: 14))
                            .frame(width: 78, alignment: .leading)
                        Toggle("", isOn: $session.systemAudioEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(MeetingTheme.teal)
                            .disabled(session.isPreparing)
                            .accessibilityLabel("同时记录系统声音")
                        Text(session.systemAudioEnabled ? "录制系统声音（会议音频、演示声音等）" : "本次仅记录麦克风，开始前可随时切换")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        sourceStatusBadge(
                            ok: session.systemAudioEnabled,
                            text: session.systemAudioEnabled ? "已开启" : "已关闭"
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                }
            }
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))

            HStack(spacing: 10) {
                Text(session.isTestingAudio ? "只检查输入电平，10 秒后自动停止；不保存音频。" : "开始时会由 macOS 请求所需的录音权限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    if session.isTestingAudio { session.stopAudioTest() } else { session.checkMicrophone() }
                } label: {
                    Label(session.isTestingAudio ? "停止检查" : "检查音源", systemImage: "waveform")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(session.isPreparing)
            }
        }
    }

    private var knowledgeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("本次会议的知识库", systemImage: "square.stack.3d.up")
                    .font(.system(size: 14, weight: .semibold))
                Picker("归档项目", selection: $session.selectedProjectID) {
                    Text("不关联项目").tag(nil as UUID?)
                    ForEach(session.knowledgeProjects) { project in
                        Text(project.name).tag(Optional(project.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 180)
                .disabled(session.isPreparing)
                Spacer()
                Button("更换资料") { openKnowledge() }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MeetingTheme.teal)
                    .buttonStyle(.plain)
                    .disabled(session.isPreparing)
            }

            VStack(spacing: 0) {
                if selectedDocuments.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(.secondary)
                        Text("未关联资料，先基于会议内容提供帮助；随时可在知识库补充。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                } else {
                    ForEach(Array(selectedDocuments.prefix(5).enumerated()), id: \.element.id) { index, doc in
                        if index > 0 { Divider().padding(.horizontal, 16) }
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 13))
                                .foregroundStyle(MeetingTheme.teal)
                            Text(doc.title)
                                .font(.system(size: 13.5))
                                .lineLimit(1)
                            Spacer()
                            Text("v\(doc.version)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    if selectedDocuments.count > 5 {
                        Divider().padding(.horizontal, 16)
                        Text("以及另外 \(selectedDocuments.count - 5) 份已选资料")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                    }
                }
            }
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private var autonomousSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("自主辅助", systemImage: "sparkle")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("在线服务设置") { openSettings() }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MeetingTheme.teal)
                    .buttonStyle(.plain)
                    .disabled(session.isPreparing)
            }
            VStack(spacing: 0) {
                autonomousSwitchRow(title: "实时整理纪要", isOn: $session.autonomousMinutesEnabled)
                Divider().padding(.horizontal, 16)
                autonomousSwitchRow(title: "识别问题并准备建议", isOn: $session.automaticQuestionsEnabled)
                Divider().padding(.horizontal, 16)
                autonomousSwitchRow(title: "发现分歧与建议追问", isOn: $session.remindersEnabled)
            }
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private func autonomousSwitchRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(MeetingTheme.teal)
                .disabled(session.isPreparing)
                .accessibilityLabel(title)
            Text(title)
                .font(.system(size: 14))
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var rightSummaryPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MeetingTheme.apricot)
                Text("会议准备")
                    .font(.system(size: 21, weight: .semibold))
            }

            VStack(spacing: 0) {
                readinessRow(
                    ok: !session.availableInputs.isEmpty,
                    text: session.availableInputs.isEmpty ? "未检测到可用麦克风" : "麦克风可用"
                )
                Divider().padding(.horizontal, 14)
                readinessRow(
                    ok: session.mode == .inPerson || session.systemAudioEnabled,
                    text: session.mode == .online
                        ? (session.systemAudioEnabled ? "系统音已开启（开始时授权）" : "仅记录麦克风（未开启系统音）")
                        : "线下单麦克风模式"
                )
                Divider().padding(.horizontal, 14)
                readinessRow(
                    ok: !selectedDocuments.isEmpty,
                    neutralWhenFalse: true,
                    text: selectedDocuments.isEmpty ? "未关联资料（可先开始）" : "\(selectedDocuments.count) 份资料已关联"
                )
                Divider().padding(.horizontal, 14)
                HStack(spacing: 10) {
                    Image(systemName: serviceReadyIcon)
                        .font(.system(size: 14))
                        .foregroundStyle(serviceReadyColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(serviceSummaryText)
                            .font(.system(size: 13.5))
                        Text("转录 \(transcriptionProvider.displayName) · 辅助 \(summaryProvider.displayName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if transcriptionKeyStatus == .absent || assistantKeyStatus == .absent {
                        Button("配置") { openSettings() }
                            .font(.caption)
                            .buttonStyle(.link)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .background(MeetingTheme.tealTint.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.teal.opacity(0.14), lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    speakerNotesExpanded.toggle()
                } label: {
                    HStack(spacing: 10) {
                        Label("说话人设置", systemImage: "headphones")
                            .font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text("录制后可关联声纹")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: speakerNotesExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)

                if speakerNotesExpanded {
                    Divider().padding(.horizontal, 14)
                    Text(transcriptionSpeakerNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                }
            }
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))

            Spacer()

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    Text("会议开始后，记录与建议会同步更新。录音保存在本机；转录和辅助请求会发往所选在线服务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                }

                if session.isPreparing {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.status).font(.callout).foregroundStyle(.secondary)
                            Text(session.preparationStageDetail).font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("取消准备") { session.cancelPreparation() }
                            .buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 12) {
                        Button {
                            session.newMeeting()
                        } label: {
                            Text("取消")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(session.isPreparing)

                        Button {
                            session.start()
                        } label: {
                            Label("开始会议", systemImage: "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(session.canStart ? MeetingTheme.teal : MeetingTheme.teal.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(!session.canStart)
                        .keyboardShortcut("r", modifiers: .command)
                    }
                }
            }
        }
        .padding(24)
        .background(MeetingTheme.assistantSurface)
    }

    private func sourceStatusBadge(ok: Bool, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle" : "minus.circle")
                .font(.system(size: 12))
            Text(text)
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(ok ? MeetingTheme.teal : .secondary)
    }

    private func readinessRow(ok: Bool, neutralWhenFalse: Bool = false, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle" : (neutralWhenFalse ? "circle.dashed" : "exclamationmark.circle"))
                .font(.system(size: 14))
                .foregroundStyle(ok ? MeetingTheme.teal : (neutralWhenFalse ? .secondary : MeetingTheme.apricot))
            Text(text)
                .font(.system(size: 13.5))
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var serviceReadyIcon: String {
        if transcriptionKeyStatus == .present && assistantKeyStatus == .present { return "checkmark.circle" }
        if transcriptionKeyStatus == .absent || assistantKeyStatus == .absent { return "exclamationmark.circle" }
        return "circle.dashed"
    }

    private var serviceReadyColor: Color {
        if transcriptionKeyStatus == .present && assistantKeyStatus == .present { return MeetingTheme.teal }
        if transcriptionKeyStatus == .absent || assistantKeyStatus == .absent { return MeetingTheme.apricot }
        return .secondary
    }

    private var serviceSummaryText: String {
        if transcriptionKeyStatus == .present && assistantKeyStatus == .present { return "在线服务配置已就绪" }
        if transcriptionKeyStatus == .absent && assistantKeyStatus == .absent { return "请先保存转录与辅助密钥" }
        if transcriptionKeyStatus == .absent { return "请先保存转录服务密钥" }
        if assistantKeyStatus == .absent { return "请先保存辅助服务密钥" }
        return "在线服务状态待确认"
    }

    private var transcriptionSpeakerNote: String {
        switch transcriptionProvider {
        case .tencent:
            return "已选腾讯云流式说话人分离（实验性）；会议中仍可逐段试听、关联联系人或拆分片段。"
        case .qwenASR:
            return "已选阿里云百炼流式转录（实验性），暂不自动区分说话人；会议中或归档后可逐段关联具体联系人。"
        case .online:
            return "线上会议默认按麦克风/系统音区分“我”与“对方”；会议中或归档后可逐段关联具体联系人。"
        }
    }

    private func refreshCredentialChecks() async {
        let checker = CredentialStatusChecker()
        let transcriptionAccount: String
        switch transcriptionProvider {
        case .tencent: transcriptionAccount = SettingsKey.tencentSecretKey
        case .qwenASR: transcriptionAccount = SettingsKey.qwenAPIKey
        case .online: transcriptionAccount = SummaryProvider.siliconFlow.rawValue
        }
        let assistantAccount = summaryProvider.rawValue
        async let tStatus = checker.status(account: transcriptionAccount)
        async let aStatus = checker.status(account: assistantAccount)
        transcriptionKeyStatus = await tStatus
        assistantKeyStatus = await aStatus
    }
}
