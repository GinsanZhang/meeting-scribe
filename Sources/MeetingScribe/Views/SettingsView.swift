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

    var body: some View {
        VStack(spacing: 0) {
        Form {
            Section("辅助模型") {
                Picker("服务商", selection: $providerRaw) {
                    ForEach(SummaryProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider.rawValue)
                    }
                }
                if providerRaw == SummaryProvider.openRouter.rawValue {
                    TextField("OpenRouter 模型", text: $openRouterModel)
                    apiKeyRow(
                        label: "OpenRouter API Key",
                        input: $openRouterKeyInput,
                        saved: $openRouterKeySaved,
                        account: SummaryProvider.openRouter.rawValue
                    )
                } else {
                    TextField("硅基流动模型", text: $siliconFlowModel)
                    apiKeyRow(
                        label: "硅基流动 API Key",
                        input: $siliconFlowKeyInput,
                        saved: $siliconFlowKeySaved,
                        account: SummaryProvider.siliconFlow.rawValue
                    )
                }
                HStack {
                    Button(testingAssistant ? "正在测试…" : "测试辅助模型") { testAssistantConnection() }
                        .disabled(testingAssistant || checkingKeys || !busyAccounts.isEmpty || !canTryAssistantConnection)
                    if testingAssistant { ProgressView().controlSize(.small) }
                    if let assistantTestResult { Text(assistantTestResult).font(.caption).foregroundStyle(.secondary) }
                }
                Text("测试仅发送一条示例问题，不使用会议内容或录音；可能产生少量服务费用。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("设置生效范围") {
                Text("辅助模型用于后续新请求；转录引擎和音源在下场会议生效。原始录音保存在本机，转录时会发送音频片段。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("云端辅助会发送相关会议文字、已有纪要与已选资料片段给所选服务商，不发送原始录音。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("转录") {
                Picker("转录服务", selection: $transcriptionProviderRaw) {
                    Text(TranscriptionProvider.online.displayName).tag(TranscriptionProvider.online.rawValue)
                    Text(TranscriptionProvider.tencent.displayName).tag(TranscriptionProvider.tencent.rawValue)
                }
                if transcriptionProviderRaw == TranscriptionProvider.tencent.rawValue {
                    apiKeyRow(label: "腾讯云 AppID", input: $tencentAppIDInput, saved: $tencentAppIDSaved, account: SettingsKey.tencentAppID)
                    apiKeyRow(label: "腾讯云 SecretId", input: $tencentSecretIDInput, saved: $tencentSecretIDSaved, account: SettingsKey.tencentSecretID)
                    apiKeyRow(label: "腾讯云 SecretKey", input: $tencentSecretKeyInput, saved: $tencentSecretKeySaved, account: SettingsKey.tencentSecretKey)
                    Text("实验性功能：会议音频会发送至腾讯云进行实时转录和说话人分离，可能产生费用。说话人标签和跨会议声纹候选都需要人工核对；该功能尚未完成真实服务验收。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("补转录仍使用硅基流动，需另行配置其密钥。")
                        .font(.caption).foregroundStyle(.secondary)
                    apiKeyRow(label: "硅基流动 API Key（补转录）", input: $siliconFlowKeyInput, saved: $siliconFlowKeySaved, account: SummaryProvider.siliconFlow.rawValue)
                } else {
                Picker("在线转录模型", selection: $onlineTranscriptionModel) {
                    Text("Qwen3-ASR-1.7B").tag(SiliconFlowSpeechRecognizer.modelID)
                    Text("SenseVoiceSmall").tag("FunAudioLLM/SenseVoiceSmall")
                    Text("TeleSpeechASR").tag("TeleAI/TeleSpeechASR")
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
                HStack {
                    Button(testingTranscription ? "正在测试…" : "测试在线转录") { testTranscriptionConnection() }
                        .disabled(testingTranscription || checkingKeys || !busyAccounts.isEmpty || !(siliconFlowKeySaved || unknownAccounts.contains(SummaryProvider.siliconFlow.rawValue)))
                    if testingTranscription { ProgressView().controlSize(.small) }
                    if let transcriptionTestResult { Text(transcriptionTestResult).font(.caption).foregroundStyle(.secondary) }
                }
                Text("测试向硅基流动发送一秒合成音，不使用麦克风或会议录音；可能产生少量服务费用。")
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("本地录音保留") {
                Picker("自动清理", selection: Binding(get: { retentionDays }, set: { value in
                    Task { await session.setRetention(value == 0 ? .keepForever : .days(value)) }
                })) {
                    Text("关闭 · 始终保留（默认）").tag(0)
                    Text("归档后保留 7 天").tag(7)
                    Text("归档后保留 30 天").tag(30)
                    Text("归档后保留 90 天").tag(90)
                }
                Text("打开应用或修改规则时检查，仅清理已到期的已归档录音及回听缓存；不会清理进行中的会议、纪要或知识资料。开启后，到期录音将不可恢复。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("界面动效") {
                Label(
                    reduceMotion ? "已减少动态效果" : "使用完整动态效果",
                    systemImage: reduceMotion ? "circle.lefthalf.filled" : "sparkles"
                )
                .accessibilityValue(reduceMotion ? "遵循系统设置，已减少动态效果" : "遵循系统设置，使用完整动态效果")
                Text("小秘书、波形进度和转录自动跟随会遵循 macOS 的“减少动态效果”设置。关闭动画后，状态仍会通过文字和按钮反馈。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("键盘快捷键") {
                VStack(alignment: .leading, spacing: 7) {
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
            Section("记住的声纹") {
                if session.rememberedVoices.isEmpty && session.remoteVoices.isEmpty { Text("尚未保存声纹。").font(.caption).foregroundStyle(.secondary) }
                ForEach(session.remoteVoices) { voice in
                    HStack {
                        Text(session.speakerContacts.first(where: { $0.id == voice.contactID })?.name ?? "联系人")
                        Text("腾讯云 · 账号 \(voice.providerAccount)").font(.caption).foregroundStyle(.secondary)
                        if voice.deletionPending == true {
                            Text("删除状态待确认").font(.caption).foregroundStyle(.orange)
                            Text("ID: \(voice.remoteID)").font(.caption).textSelection(.enabled)
                            Button("云端已删除，清除本机记录") { clearingRemoteVoice = voice.id }.disabled(isDeletingRemoteVoice)
                        }
                        Spacer()
                        Button(voice.deletionPending == true ? "重试删除" : "删除云端声纹") { deletingRemoteVoice = voice.id }.disabled(isDeletingRemoteVoice)
                    }
                }
                ForEach(session.rememberedVoices) { voice in
                    HStack {
                        Text(session.speakerContacts.first(where: { $0.id == voice.contactID })?.name ?? "联系人")
                        Spacer()
                        Button("删除参考") { Task { await session.forgetVoice(voice.id) } }
                    }
                }
                Text("云端候选需主动查找并人工确认；历史本地声纹不会用于自动识别。删除参考不改变历史会议中已确认的身份。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("线下会议") {
                Text(transcriptionProviderRaw == TranscriptionProvider.tencent.rawValue ? "腾讯云说话人标签为候选结果，请核对后关联身份。" : "当前使用硅基流动转录，暂不自动区分线下说话人。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if !notice.isEmpty {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(16)
        }
        .frame(width: 560, height: 640)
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
        let statuses = await [
            (SummaryProvider.openRouter.rawValue, openRouter), (SummaryProvider.siliconFlow.rawValue, siliconFlow),
            (SettingsKey.tencentAppID, appID), (SettingsKey.tencentSecretID, secretID), (SettingsKey.tencentSecretKey, secretKey)
        ]
        guard !Task.isCancelled else { return }
        let values = Dictionary(uniqueKeysWithValues: statuses)
        openRouterKeySaved = values[SummaryProvider.openRouter.rawValue] == .present
        siliconFlowKeySaved = values[SummaryProvider.siliconFlow.rawValue] == .present
        tencentAppIDSaved = values[SettingsKey.tencentAppID] == .present
        tencentSecretIDSaved = values[SettingsKey.tencentSecretID] == .present
        tencentSecretKeySaved = values[SettingsKey.tencentSecretKey] == .present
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
        HStack(spacing: 10) {
            Text(shortcut)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .frame(width: 42, alignment: .leading)
                .foregroundStyle(.teal)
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
        HStack {
            SecureField(label, text: input)
            if checkingKeys || busyAccounts.contains(account) { ProgressView().controlSize(.small) }
            if unknownAccounts.contains(account) && !checkingKeys {
                Text("状态未知").font(.caption).foregroundStyle(.orange)
                Button("重查") { Task { await refreshKeyStatuses() } }.disabled(!busyAccounts.isEmpty)
            }
            if saved.wrappedValue {
                Text("已保存")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("删除") {
                    deletingAccount = account
                }.disabled(busyAccounts.contains(account) || checkingKeys)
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
            }.disabled(input.wrappedValue.isEmpty || busyAccounts.contains(account) || checkingKeys)
        }
    }
}
