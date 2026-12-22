import SwiftUI
import MeetingScribeCore

/// Online providers and API keys stored in the application's local configuration.
struct SettingsView: View {
    @ObservedObject var session: MeetingSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.summaryProvider) private var providerRaw = SummaryProvider.siliconFlow.rawValue
    @AppStorage(SettingsKey.openRouterModel) private var openRouterModel = SummaryProvider.openRouter.defaultModel
    @AppStorage(SettingsKey.siliconFlowModel) private var siliconFlowModel = SummaryProvider.siliconFlow.defaultModel
    @AppStorage(SettingsKey.transcriptionProvider) private var transcriptionProviderRaw = TranscriptionProvider.online.rawValue
    @AppStorage(SettingsKey.onlineTranscriptionModel) private var onlineTranscriptionModel = SiliconFlowSpeechRecognizer.modelID
    @AppStorage(SettingsKey.expectedSpeakers) private var expectedSpeakers = 0
    @AppStorage(SettingsKey.glossary) private var glossaryText = ""
    @AppStorage(SettingsKey.speechSeparationEnabled) private var speechSeparationEnabled = false

    @State private var openRouterKeyInput = ""
    @State private var siliconFlowKeyInput = ""
    @State private var openRouterKeySaved = false
    @State private var siliconFlowKeySaved = false
    @State private var tencentAppIDInput = ""
    @State private var tencentSecretIDInput = ""
    @State private var tencentSecretKeyInput = ""
    @State private var tencentAppIDSaved = false
    @State private var tencentSecretIDSaved = false
    @State private var tencentSecretKeySaved = false
    @State private var qwenAPIKeyInput = ""
    @State private var qwenWorkspaceIDInput = ""
    @State private var qwenAPIKeySaved = false
    @State private var qwenWorkspaceIDSaved = false
    @State private var notice = ""
    @State private var checkingKeys = true
    @State private var unknownAccounts: Set<String> = []
    @State private var busyAccounts: Set<String> = []
    @State private var deletingAccount: String?
    @State private var deletingRemoteVoice: UUID?
    @State private var clearingRemoteVoice: UUID?
    @State private var isDeletingRemoteVoice = false
    @State private var testingAssistant = false
    @State private var assistantTestResult: String?
    @State private var assistantTestID = UUID()
    @State private var testingTranscription = false
    @State private var transcriptionTestResult: String?
    @State private var transcriptionTestID = UUID()
    @State private var separationModelInstalled = false
    @State private var separationDownloading = false
    @State private var separationProgress: Double = 0
    @State private var separationNotice = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .frame(width: 36, height: 36)
                    .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("设置").font(.system(size: 20, weight: .semibold))
                    Text("配置在线服务、本地录音保留与声纹参考。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Text("完成")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !notice.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle").foregroundStyle(MeetingTheme.teal)
                            Text(notice).font(.caption)
                            Spacer()
                            Button { notice = "" } label: { Image(systemName: "xmark").font(.caption2) }.buttonStyle(.plain)
                        }
                        .padding(11)
                        .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 10))
                    }

                    assistantSection
                    scopeNoticeSection
                    transcriptionSection
                    retentionSection
                    motionAndShortcutsSection
                    voicesSection
                    offlineNoticeSection
                }
                .padding(24)
            }
        }
        .frame(width: 640, height: 680)
        .background(MeetingTheme.paper)
        .onChange(of: providerRaw) { _, _ in resetAssistantTest() }
        .onChange(of: openRouterModel) { _, _ in resetAssistantTest() }
        .onChange(of: siliconFlowModel) { _, _ in resetAssistantTest() }
        .onChange(of: onlineTranscriptionModel) { _, _ in resetTranscriptionTest() }
        .onChange(of: busyAccounts) { _, _ in resetAssistantTest(); resetTranscriptionTest() }
        .task {
            providerRaw = SummaryProvider.active(for: providerRaw).rawValue
            transcriptionProviderRaw = TranscriptionProvider.active(for: transcriptionProviderRaw).rawValue
            if !SiliconFlowSpeechRecognizer.supportedModels.contains(onlineTranscriptionModel) {
                onlineTranscriptionModel = SiliconFlowSpeechRecognizer.modelID
            }
            await session.loadDataManagement(); await session.refreshContacts()
        }
        .task {
            await refreshKeyStatuses()
        }
        .task {
            await refreshSpeechSeparationStatus()
        }
        .confirmationDialog("删除本机保存的这个服务密钥？之后需要重新输入才能使用云端辅助。", isPresented: Binding(get: { deletingAccount != nil }, set: { if !$0 { deletingAccount = nil } })) {
            Button("删除密钥", role: .destructive) {
                guard let account = deletingAccount else { return }
                deletingAccount = nil
                busyAccounts.insert(account)
                Task {
                    await CredentialReader().invalidate(account: account)
                    let deleted = await Task.detached { LocalCredentialStore.shared.delete(account: account) }.value
                    await CredentialReader().invalidate(account: account)
                    busyAccounts.remove(account)
                    if deleted {
                        unknownAccounts.remove(account)
                        switch account {
                        case SummaryProvider.openRouter.rawValue: openRouterKeySaved = false
                        case SummaryProvider.siliconFlow.rawValue: siliconFlowKeySaved = false
                        case SettingsKey.tencentAppID: tencentAppIDSaved = false
                        case SettingsKey.tencentSecretID: tencentSecretIDSaved = false
                        case SettingsKey.tencentSecretKey: tencentSecretKeySaved = false
                        case SettingsKey.qwenAPIKey: qwenAPIKeySaved = false
                        case SettingsKey.qwenWorkspaceID: qwenWorkspaceIDSaved = false
                        default: break
                        }
                        notice = "已删除本机保存的服务密钥。"
                    } else { notice = "删除失败，请检查应用配置目录的写入权限后重试。" }
                }
            }
            Button("取消", role: .cancel) { deletingAccount = nil }
        }
        .confirmationDialog("删除该腾讯云声纹？删除后不能再用于匹配；历史会议中已确认的身份不会改变。", isPresented: Binding(get: { deletingRemoteVoice != nil }, set: { if !$0 { deletingRemoteVoice = nil } })) {
            Button("删除云端声纹", role: .destructive) {
                guard let id = deletingRemoteVoice else { return }
                deletingRemoteVoice = nil
                isDeletingRemoteVoice = true
                Task {
                    do { try await session.deleteRemoteVoice(id); notice = "云端声纹已删除。" }
                    catch { notice = "声纹删除未完成，请检查云端和本机记录：\(error.localizedDescription)" }
                    isDeletingRemoteVoice = false
                }
            }
            Button("取消", role: .cancel) { deletingRemoteVoice = nil }
        }
        .confirmationDialog("请先在腾讯云账号中确认该声纹已删除。此操作只清除本机记录，不会删除云端声纹。", isPresented: Binding(get: { clearingRemoteVoice != nil }, set: { if !$0 { clearingRemoteVoice = nil } })) {
            Button("已确认云端删除，清除本机记录", role: .destructive) {
                guard let id = clearingRemoteVoice else { return }
                clearingRemoteVoice = nil
                Task {
                    do { try await session.clearConfirmedDeletedRemoteVoice(id); notice = "已清除本机声纹记录。" }
                    catch { notice = "本机记录未能清除：\(error.localizedDescription)" }
                }
            }
            Button("取消", role: .cancel) { clearingRemoteVoice = nil }
        }
    }

    private var assistantSection: some View {
        settingsCard(title: "辅助模型", icon: "sparkle") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("服务商").font(.system(size: 13.5, weight: .medium)).frame(width: 96, alignment: .leading)
                    Picker("服务商", selection: $providerRaw) {
                        ForEach(SummaryProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                if providerRaw == SummaryProvider.openRouter.rawValue {
                    HStack {
                        Text("OpenRouter 模型").font(.system(size: 13.5, weight: .medium)).frame(width: 112, alignment: .leading)
                        TextField("OpenRouter 模型", text: $openRouterModel)
                            .textFieldStyle(.roundedBorder)
                    }
                    apiKeyRow(
                        label: "OpenRouter API Key",
                        input: $openRouterKeyInput,
                        saved: $openRouterKeySaved,
                        account: SummaryProvider.openRouter.rawValue
                    )
                } else {
                    HStack {
                        Text("硅基流动模型").font(.system(size: 13.5, weight: .medium)).frame(width: 112, alignment: .leading)
                        TextField("硅基流动模型", text: $siliconFlowModel)
                            .textFieldStyle(.roundedBorder)
                    }
                    apiKeyRow(
                        label: "硅基流动 API Key",
                        input: $siliconFlowKeyInput,
                        saved: $siliconFlowKeySaved,
                        account: SummaryProvider.siliconFlow.rawValue
                    )
                }

                HStack(spacing: 10) {
                    Button(testingAssistant ? "正在测试…" : "测试辅助模型") { testAssistantConnection() }
                        .buttonStyle(.bordered)
                        .disabled(testingAssistant || checkingKeys || !busyAccounts.isEmpty || !canTryAssistantConnection)
                    if testingAssistant { ProgressView().controlSize(.small) }
                    if let assistantTestResult { Text(assistantTestResult).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                }
                Text("测试仅发送一条示例问题，不使用会议内容或录音；可能产生少量服务费用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var scopeNoticeSection: some View {
        settingsCard(title: "设置生效范围", icon: "info.circle") {
            VStack(alignment: .leading, spacing: 6) {
                Text("辅助模型用于后续新请求；转录引擎和音源在下场会议生效。原始录音保存在本机，转录时会发送音频片段。")
                Text("云端辅助会发送相关会议文字、已有纪要与已选资料片段给所选服务商，不发送原始录音。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineSpacing(3)
        }
    }

    private var transcriptionSection: some View {
        settingsCard(title: "在线转录", icon: "waveform") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("转录服务").font(.system(size: 13.5, weight: .medium)).frame(width: 96, alignment: .leading)
                    Picker("转录服务", selection: $transcriptionProviderRaw) {
                        Text(TranscriptionProvider.online.displayName).tag(TranscriptionProvider.online.rawValue)
                        Text(TranscriptionProvider.tencent.displayName).tag(TranscriptionProvider.tencent.rawValue)
                        Text(TranscriptionProvider.qwenASR.displayName).tag(TranscriptionProvider.qwenASR.rawValue)
                    }
                    .labelsHidden()
                }

                if transcriptionProviderRaw == TranscriptionProvider.tencent.rawValue {
                    apiKeyRow(label: "腾讯云 AppID", input: $tencentAppIDInput, saved: $tencentAppIDSaved, account: SettingsKey.tencentAppID)
                    apiKeyRow(label: "腾讯云 SecretId", input: $tencentSecretIDInput, saved: $tencentSecretIDSaved, account: SettingsKey.tencentSecretID)
                    apiKeyRow(label: "腾讯云 SecretKey", input: $tencentSecretKeyInput, saved: $tencentSecretKeySaved, account: SettingsKey.tencentSecretKey)
                    Text("实验性功能：会议音频会发送至腾讯云进行实时转录和说话人分离，可能产生费用。说话人标签和跨会议声纹候选都需要人工核对；该功能尚未完成真实服务验收。")
                        .font(.caption)
                        .foregroundStyle(MeetingTheme.apricot)
                    Text("补转录仍使用硅基流动，需另行配置其密钥。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    apiKeyRow(label: "硅基流动 API Key（补转录）", input: $siliconFlowKeyInput, saved: $siliconFlowKeySaved, account: SummaryProvider.siliconFlow.rawValue)
                } else if transcriptionProviderRaw == TranscriptionProvider.qwenASR.rawValue {
                    apiKeyRow(label: "阿里云百炼 API Key", input: $qwenAPIKeyInput, saved: $qwenAPIKeySaved, account: SettingsKey.qwenAPIKey)
                    apiKeyRow(label: "接入地址 / 空间 ID（可留空）", input: $qwenWorkspaceIDInput, saved: $qwenWorkspaceIDSaved, account: SettingsKey.qwenWorkspaceID)
                    Text("留空使用千问平台北京地址（wss://cn-beijing.maas.qianwenaiapi.com/api-ws/v1/inference）；页面若给出 https://cn-beijing.maas.qianwenaiapi.com/compatible-mode/v1，可直接粘贴；阿里云百炼也可填业务空间 ID（WorkspaceId）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("实验性功能：使用阿里云百炼 / 千问平台 Qwen-Audio-3.1-ASR-Flash-Streaming 流式识别，会议音频会实时发送并可能产生费用。专有名词与联系人姓名会作为即时热词随任务发送；识别结果带句级时间戳。已在千问平台北京地址完成静音连接验证，尚需真实会议验收。")
                        .font(.caption)
                        .foregroundStyle(MeetingTheme.apricot)
                    HStack(spacing: 10) {
                        Button(testingTranscription ? "正在测试…" : "测试流式连接") { testQwenTranscriptionConnection() }
                            .buttonStyle(.bordered)
                            .disabled(testingTranscription || checkingKeys || !busyAccounts.isEmpty || !(qwenAPIKeySaved || unknownAccounts.contains(SettingsKey.qwenAPIKey)))
                        if testingTranscription { ProgressView().controlSize(.small) }
                        if let transcriptionTestResult { Text(transcriptionTestResult).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                    }
                    Text("测试只建立一个一秒静音的流式识别任务，不发送麦克风或会议录音；可能产生极少量服务费用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("补转录仍使用硅基流动，需另行配置其密钥。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    apiKeyRow(label: "硅基流动 API Key（补转录）", input: $siliconFlowKeyInput, saved: $siliconFlowKeySaved, account: SummaryProvider.siliconFlow.rawValue)
                } else {
                    HStack {
                        Text("转录模型").font(.system(size: 13.5, weight: .medium)).frame(width: 96, alignment: .leading)
                        Picker("在线转录模型", selection: $onlineTranscriptionModel) {
                            Text("Qwen3-ASR-1.7B").tag(SiliconFlowSpeechRecognizer.modelID)
                            Text("SenseVoiceSmall").tag("FunAudioLLM/SenseVoiceSmall")
                            Text("TeleSpeechASR").tag("TeleAI/TeleSpeechASR")
                        }
                        .labelsHidden()
                    }
                    apiKeyRow(
                        label: "硅基流动 API Key（在线转录）",
                        input: $siliconFlowKeyInput,
                        saved: $siliconFlowKeySaved,
                        account: SummaryProvider.siliconFlow.rawValue
                    )
                    Text("在线识别按音频片段发送到硅基流动；原始会议录音仍保存在本机，识别会有几秒延迟并产生服务费用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button(testingTranscription ? "正在测试…" : "测试在线转录") { testTranscriptionConnection() }
                            .buttonStyle(.bordered)
                            .disabled(testingTranscription || checkingKeys || !busyAccounts.isEmpty || !(siliconFlowKeySaved || unknownAccounts.contains(SummaryProvider.siliconFlow.rawValue)))
                        if testingTranscription { ProgressView().controlSize(.small) }
                        if let transcriptionTestResult { Text(transcriptionTestResult).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                    }
                    Text("测试向硅基流动发送一秒合成音，不使用麦克风或会议录音；可能产生少量服务费用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if transcriptionProviderRaw != TranscriptionProvider.tencent.rawValue {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("专有名词与别名").font(.system(size: 13.5, weight: .medium))
                        TextEditor(text: $glossaryText)
                            .font(.system(size: 12.5))
                            .frame(height: 64)
                            .padding(4)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                        Text(transcriptionProviderRaw == TranscriptionProvider.qwenASR.rawValue
                             ? "每行一个名词，会作为即时热词随百炼流式任务发送（已关联联系人姓名自动加入）；下一场会议生效。"
                             : "每行一个名词，转录后会把同音错字改回（如 夏总 纠正 下总）。非谐音的误识别写成“夏总=下属,下总”。已关联联系人的姓名会自动参与纠错；下一场会议生效。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                    }
                }

                if transcriptionProviderRaw == TranscriptionProvider.online.rawValue {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("多人同时说话时分离人声（实验）").font(.system(size: 13.5, weight: .medium))
                                Text(separationStatusText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(2)
                            }
                            Spacer()
                            if separationDownloading {
                                HStack(spacing: 6) {
                                    ProgressView(value: separationProgress).frame(width: 80)
                                    Text("\(Int(separationProgress * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            } else if separationModelInstalled {
                                Toggle("", isOn: $speechSeparationEnabled).labelsHidden().toggleStyle(.switch)
                            } else {
                                Button("下载模型（约 190 MB）") { Task { await installSpeechSeparationModel() } }
                                    .buttonStyle(.bordered)
                            }
                        }
                        if !separationNotice.isEmpty {
                            Text(separationNotice).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("本机模型只处理同时说话的两个人：拆分后分别识别并标为“说话人 1/2”（按音高排序，非声纹确认）。模型文件来自开源 MossFormer2-SS CoreML 转换，音频不上传；只对面对面会议生效，下一场会议开始使用。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                    }
                }
            }
        }
    }

    private var offlineNoticeText: String {
        switch TranscriptionProvider.active(for: transcriptionProviderRaw) {
        case .tencent:
            return "腾讯云说话人标签为候选结果，请核对后关联身份。"
        case .qwenASR:
            return "当前使用阿里云百炼流式转录，暂不自动区分线下说话人；说话人标签为候选结果，请核对后关联身份。"
        case .online:
            return speechSeparationEnabled
                ? "当前使用硅基流动转录；多人同时说话时会由本机模型拆分并标为“说话人 1/2”，标签按音高排序，需人工核对。"
                : "当前使用硅基流动转录，暂不自动区分线下说话人。"
        }
    }

    private var separationStatusText: String {
        if separationDownloading { return "正在下载人声分离模型，请保持网络连接…" }
        if separationModelInstalled {
            return speechSeparationEnabled
                ? "已开启：下一场面对面会议中，两人同时说话会拆开分别识别。"
                : "模型已安装，当前未开启。"
        }
        return "尚未安装人声分离模型。"
    }

    private func refreshSpeechSeparationStatus() async {
        separationModelInstalled = await SpeechSeparationModelStore.shared.isInstalled()
        if !separationModelInstalled { speechSeparationEnabled = false }
    }

    private func installSpeechSeparationModel() async {
        guard !separationDownloading else { return }
        separationDownloading = true
        separationProgress = 0
        separationNotice = ""
        do {
            try await SpeechSeparationModelStore.shared.install { value in
                Task { @MainActor in separationProgress = value }
            }
            separationModelInstalled = await SpeechSeparationModelStore.shared.isInstalled()
            if separationModelInstalled { speechSeparationEnabled = true }
        } catch {
            separationNotice = "安装失败：\(error.localizedDescription)"
        }
        separationDownloading = false
    }

    private var retentionSection: some View {
        settingsCard(title: "本地录音保留", icon: "internaldrive") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("自动清理").font(.system(size: 13.5, weight: .medium)).frame(width: 96, alignment: .leading)
                    Picker("自动清理", selection: Binding(get: { retentionDays }, set: { value in
                        Task { await session.setRetention(value == 0 ? .keepForever : .days(value)) }
                    })) {
                        Text("关闭 · 始终保留（默认）").tag(0)
                        Text("归档后保留 7 天").tag(7)
                        Text("归档后保留 30 天").tag(30)
                        Text("归档后保留 90 天").tag(90)
                    }
                    .labelsHidden()
                }
                Text("打开应用或修改规则时检查，仅清理已到期的已归档录音及回听缓存；不会清理进行中的会议、纪要或知识资料。开启后，到期录音将不可恢复。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var motionAndShortcutsSection: some View {
        settingsCard(title: "动效与键盘快捷键", icon: "keyboard") {
            VStack(alignment: .leading, spacing: 12) {
                Label(
                    reduceMotion ? "已减少动态效果" : "使用完整动态效果",
                    systemImage: reduceMotion ? "circle.lefthalf.filled" : "sparkles"
                )
                .font(.system(size: 13.5, weight: .medium))
                .accessibilityValue(reduceMotion ? "遵循系统设置，已减少动态效果" : "遵循系统设置，使用完整动态效果")

                Text("小秘书、波形进度和转录自动跟随会遵循 macOS 的“减少动态效果”设置。关闭动画后，状态仍会通过文字和按钮反馈。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    shortcutRow("⌘N", "新建会议")
                    shortcutRow("⌘R", "开始会议")
                    shortcutRow("⌘S", "停止录制 / 保存归档")
                    shortcutRow("⌘1", "当前会议")
                    shortcutRow("⌘2", "会议记录")
                    shortcutRow("⌘3", "知识库")
                    shortcutRow("⌘,", "打开设置")
                }

                Text("这些快捷键不依赖完整 Tab 焦点；打开 macOS“全键盘访问”后，还可以用 Tab 访问更多控件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var voicesSection: some View {
        settingsCard(title: "记住的声纹", icon: "person.wave.2") {
            VStack(alignment: .leading, spacing: 10) {
                if session.rememberedVoices.isEmpty && session.remoteVoices.isEmpty {
                    Text("尚未保存声纹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(session.remoteVoices) { voice in
                    HStack {
                        Text(session.speakerContacts.first(where: { $0.id == voice.contactID })?.name ?? "联系人")
                            .font(.system(size: 13.5, weight: .medium))
                        Text("腾讯云 · 账号 \(voice.providerAccount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if voice.deletionPending == true {
                            Text("删除状态待确认").font(.caption).foregroundStyle(MeetingTheme.apricot)
                            Text("ID: \(voice.remoteID)").font(.caption).textSelection(.enabled)
                            Button("云端已删除，清除本机记录") { clearingRemoteVoice = voice.id }
                                .disabled(isDeletingRemoteVoice)
                        }
                        Spacer()
                        Button(voice.deletionPending == true ? "重试删除" : "删除云端声纹") { deletingRemoteVoice = voice.id }
                            .disabled(isDeletingRemoteVoice)
                    }
                }
                ForEach(session.rememberedVoices) { voice in
                    HStack {
                        Text(session.speakerContacts.first(where: { $0.id == voice.contactID })?.name ?? "联系人")
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        Button("删除参考") { Task { await session.forgetVoice(voice.id) } }
                    }
                }
                Text("云端候选需主动查找并人工确认；历史本地声纹不会用于自动识别。删除参考不改变历史会议中已确认的身份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var offlineNoticeSection: some View {
        settingsCard(title: "线下会议说明", icon: "person.2") {
            Text(offlineNoticeText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func settingsCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
    }

    private var retentionDays: Int { if case .days(let value) = session.retention { value } else { 0 } }

    private var canTryAssistantConnection: Bool {
        let provider = SummaryProvider.active(for: providerRaw)
        let isSaved = provider == .openRouter ? openRouterKeySaved : siliconFlowKeySaved
        return isSaved || unknownAccounts.contains(provider.rawValue)
    }

    private func refreshKeyStatuses() async {
        checkingKeys = true
        let checker = CredentialStatusChecker()
        async let openRouter = checker.status(account: SummaryProvider.openRouter.rawValue)
        async let siliconFlow = checker.status(account: SummaryProvider.siliconFlow.rawValue)
        async let appID = checker.status(account: SettingsKey.tencentAppID)
        async let secretID = checker.status(account: SettingsKey.tencentSecretID)
        async let secretKey = checker.status(account: SettingsKey.tencentSecretKey)
        async let qwenKey = checker.status(account: SettingsKey.qwenAPIKey)
        async let qwenWorkspace = checker.status(account: SettingsKey.qwenWorkspaceID)
        let statuses = await [
            (SummaryProvider.openRouter.rawValue, openRouter), (SummaryProvider.siliconFlow.rawValue, siliconFlow),
            (SettingsKey.tencentAppID, appID), (SettingsKey.tencentSecretID, secretID), (SettingsKey.tencentSecretKey, secretKey),
            (SettingsKey.qwenAPIKey, qwenKey), (SettingsKey.qwenWorkspaceID, qwenWorkspace)
        ]
        guard !Task.isCancelled else { return }
        let values = Dictionary(uniqueKeysWithValues: statuses)
        openRouterKeySaved = values[SummaryProvider.openRouter.rawValue] == .present
        siliconFlowKeySaved = values[SummaryProvider.siliconFlow.rawValue] == .present
        tencentAppIDSaved = values[SettingsKey.tencentAppID] == .present
        tencentSecretIDSaved = values[SettingsKey.tencentSecretID] == .present
        tencentSecretKeySaved = values[SettingsKey.tencentSecretKey] == .present
        qwenAPIKeySaved = values[SettingsKey.qwenAPIKey] == .present
        qwenWorkspaceIDSaved = values[SettingsKey.qwenWorkspaceID] == .present
        unknownAccounts = Set(statuses.filter { $0.1 == .unknown }.map(\.0))
        checkingKeys = false
    }

    private func resetAssistantTest() {
        assistantTestID = UUID()
        testingAssistant = false
        assistantTestResult = nil
    }

    private func testAssistantConnection() {
        let requestID = UUID()
        assistantTestID = requestID
        testingAssistant = true
        assistantTestResult = nil
        Task {
            do {
                try await AssistantConnectionCheck.run(using: SettingsAssistantModel())
                guard assistantTestID == requestID else { return }
                assistantTestResult = "连接成功，模型已返回答案。"
            } catch {
                guard assistantTestID == requestID else { return }
                assistantTestResult = "测试失败：\(error.localizedDescription)"
            }
            testingAssistant = false
        }
    }

    private func resetTranscriptionTest() {
        transcriptionTestID = UUID()
        testingTranscription = false
        transcriptionTestResult = nil
    }

    private func testQwenTranscriptionConnection() {
        let requestID = UUID()
        transcriptionTestID = requestID
        testingTranscription = true
        transcriptionTestResult = nil
        Task {
            do {
                guard let credentials = try await CredentialReader().qwenCredentials() else {
                    throw QwenASRConfigurationError.missingCredentials
                }
                try await QwenASRConnectionCheck.run(credentials: credentials)
                guard transcriptionTestID == requestID else { return }
                transcriptionTestResult = "连接成功，百炼流式任务已建立并正常结束。"
            } catch {
                guard transcriptionTestID == requestID else { return }
                transcriptionTestResult = "测试失败：\(error.localizedDescription)"
            }
            testingTranscription = false
        }
    }

    private func testTranscriptionConnection() {
        let requestID = UUID()
        transcriptionTestID = requestID
        testingTranscription = true
        transcriptionTestResult = nil
        Task {
            let modelID = onlineTranscriptionModel
            let recognizer = SiliconFlowSpeechRecognizer(apiKeyProvider: {
                try await CredentialReader().read(account: SummaryProvider.siliconFlow.rawValue)
            }, modelID: modelID)
            do {
                try await TranscriptionConnectionCheck.run(using: recognizer)
                guard transcriptionTestID == requestID else { return }
                transcriptionTestResult = "连接成功，服务已响应。"
            } catch {
                guard transcriptionTestID == requestID else { return }
                transcriptionTestResult = "测试失败：\(error.localizedDescription)"
            }
            testingTranscription = false
        }
    }

    private func shortcutRow(_ shortcut: String, _ action: String) -> some View {
        HStack(spacing: 8) {
            Text(shortcut)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(MeetingTheme.teal)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 6))
            Text(action).font(.callout)
            Spacer()
        }
        .accessibilityElement(children: .ignore)
        // Use an explicit representation and verbatim label so VoiceOver does
        // not expose SwiftUI's interpolation placeholder names instead of the
        // actual shortcut and action. The representation also replaces the
        // visual HStack for AX clients that ignore custom labels on groups.
        .accessibilityRepresentation {
            Text(verbatim: "快捷键 " + shortcut + "：" + action)
        }
        .accessibilityLabel(Text(verbatim: "快捷键 " + shortcut + "：" + action))
    }

    private func apiKeyRow(
        label: String,
        input: Binding<String>,
        saved: Binding<Bool>,
        account: String
    ) -> some View {
        HStack(spacing: 8) {
            SecureField(label, text: input)
                .textFieldStyle(.roundedBorder)
            if checkingKeys || busyAccounts.contains(account) { ProgressView().controlSize(.small) }
            if unknownAccounts.contains(account) && !checkingKeys {
                Text("状态未知").font(.caption).foregroundStyle(MeetingTheme.apricot)
                Button("重查") { Task { await refreshKeyStatuses() } }.disabled(!busyAccounts.isEmpty)
            }
            if saved.wrappedValue {
                Text("已保存")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(MeetingTheme.tealTint, in: Capsule())
                Button("删除") {
                    deletingAccount = account
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(busyAccounts.contains(account) || checkingKeys)
            }
            Button(saved.wrappedValue ? "更新" : "保存") {
                let secret = input.wrappedValue
                guard !secret.isEmpty else { return }
                busyAccounts.insert(account)
                Task {
                    await CredentialReader().invalidate(account: account)
                    let success = await Task.detached { LocalCredentialStore.shared.save(secret, account: account) }.value
                    await CredentialReader().invalidate(account: account)
                    busyAccounts.remove(account)
                    if success {
                        input.wrappedValue = ""
                        saved.wrappedValue = true
                        unknownAccounts.remove(account)
                        notice = "\(label) 已保存到应用本地配置。"
                    } else { notice = "保存失败，请检查应用配置目录的写入权限后重试。" }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(input.wrappedValue.isEmpty || busyAccounts.contains(account) || checkingKeys)
        }
    }
}
