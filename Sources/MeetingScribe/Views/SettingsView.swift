import SwiftUI
import MeetingScribeCore

/// Summarizer provider, Whisper model, API keys (Keychain).
/// Keys are never shown back and never leave the Keychain.
struct SettingsView: View {
    @ObservedObject var session: MeetingSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.summaryProvider) private var providerRaw = SummaryProvider.ollama.rawValue
    @AppStorage(SettingsKey.ollamaModel) private var ollamaModel = SummaryProvider.ollama.defaultModel
    @AppStorage(SettingsKey.openRouterModel) private var openRouterModel = SummaryProvider.openRouter.defaultModel
    @AppStorage(SettingsKey.siliconFlowModel) private var siliconFlowModel = SummaryProvider.siliconFlow.defaultModel
    @AppStorage(SettingsKey.transcriptionProvider) private var transcriptionProviderRaw = TranscriptionProvider.local.rawValue
    @AppStorage(SettingsKey.whisperModel) private var whisperModel = "openai_whisper-base"
    @AppStorage(SettingsKey.expectedSpeakers) private var expectedSpeakers = 0

    @State private var openRouterKeyInput = ""
    @State private var siliconFlowKeyInput = ""
    @State private var openRouterKeySaved = false
    @State private var siliconFlowKeySaved = false
    @State private var notice = ""
    @State private var checkingKeys = true
    @State private var busyAccounts: Set<String> = []
    @State private var deletingAccount: String?

    var body: some View {
        VStack(spacing: 0) {
        Form {
            Section("辅助模型") {
                Picker("服务商", selection: $providerRaw) {
                    ForEach(SummaryProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider.rawValue)
                    }
                }
                if providerRaw == SummaryProvider.ollama.rawValue {
                    TextField("Ollama 模型", text: $ollamaModel)
                    Text("需要本机运行 ollama serve，例如：ollama pull qwen2.5:3b")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if providerRaw == SummaryProvider.openRouter.rawValue {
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
            }
            Section("设置生效范围") {
                Text("辅助模型用于后续新请求；转录引擎和音源在下场会议生效。录音始终在本机处理。")
                    .font(.caption).foregroundStyle(.secondary)
                if providerRaw != SummaryProvider.ollama.rawValue {
                    Text("云端辅助会发送相关会议文字、已有纪要与已选资料片段给所选服务商，不发送原始录音。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("转录") {
                Picker("识别引擎", selection: $transcriptionProviderRaw) {
                    ForEach(TranscriptionProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider.rawValue)
                    }
                }
                if transcriptionProviderRaw == TranscriptionProvider.online.rawValue {
                    apiKeyRow(
                        label: "硅基流动 API Key（Qwen3-ASR-1.7B）",
                        input: $siliconFlowKeyInput,
                        saved: $siliconFlowKeySaved,
                        account: SummaryProvider.siliconFlow.rawValue
                    )
                    Text("在线识别按音频片段发送到硅基流动；原始会议录音仍保存在本机，识别会有几秒延迟并产生服务费用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Whisper 模型", selection: $whisperModel) {
                        Text("base（多语言，约 145 MB，默认）").tag("openai_whisper-base")
                        Text("small（多语言，约 466 MB）").tag("openai_whisper-small")
                        Text("large-v3-turbo").tag("large-v3-v20240930_626MB")
                        Text("tiny（最快调试用）").tag("openai_whisper-tiny")
                    }
                    Text("首次运行会从 Hugging Face 下载所选模型，之后离线可用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                if session.rememberedVoices.isEmpty { Text("尚未记住声纹。可从发言的说话人标签中选择记住。").font(.caption).foregroundStyle(.secondary) }
                ForEach(session.rememberedVoices) { voice in
                    HStack {
                        Text(session.speakerContacts.first(where: { $0.id == voice.contactID })?.name ?? "联系人")
                        Spacer()
                        Button("删除参考") { Task { await session.forgetVoice(voice.id) } }
                    }
                }
                Text("删除后不再使用该参考推荐身份，历史会议中确认过的身份保持原样。").font(.caption).foregroundStyle(.secondary)
            }

            Section("线下会议") {
                Stepper(
                    "预期发言人数：\(expectedSpeakers == 0 ? "自动判断" : "\(expectedSpeakers) 人")",
                    value: $expectedSpeakers, in: 0...10
                )
                Text("告诉声纹模型大概几个人，能提高区分准确率；0 为自动判断。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
        .task { await session.loadDataManagement(); await session.refreshContacts() }
        .task {
            let statuses = await Task.detached {
                (KeychainStore.contains(account: SummaryProvider.openRouter.rawValue), KeychainStore.contains(account: SummaryProvider.siliconFlow.rawValue))
            }.value
            guard !Task.isCancelled else { return }
            openRouterKeySaved = statuses.0
            siliconFlowKeySaved = statuses.1
            checkingKeys = false
        }
        .confirmationDialog("删除本机保存的这个服务密钥？之后需要重新输入才能使用云端辅助。", isPresented: Binding(get: { deletingAccount != nil }, set: { if !$0 { deletingAccount = nil } })) {
            Button("删除密钥", role: .destructive) {
                guard let account = deletingAccount else { return }
                deletingAccount = nil
                busyAccounts.insert(account)
                Task {
                    let deleted = await Task.detached { KeychainStore.delete(account: account) }.value
                    busyAccounts.remove(account)
                    if deleted {
                        if account == SummaryProvider.openRouter.rawValue { openRouterKeySaved = false } else { siliconFlowKeySaved = false }
                        notice = "已删除本机保存的服务密钥。"
                    } else { notice = "删除失败，请解锁系统钥匙串后重试。" }
                }
            }
            Button("取消", role: .cancel) { deletingAccount = nil }
        }
    }

    private var retentionDays: Int { if case .days(let value) = session.retention { value } else { 0 } }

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
                    let success = await Task.detached { KeychainStore.save(secret, account: account) }.value
                    busyAccounts.remove(account)
                    if success {
                        input.wrappedValue = ""
                        saved.wrappedValue = true
                        notice = "\(label) 已存入本机钥匙串。"
                    } else { notice = "保存失败，原有密钥保持不变。请解锁系统钥匙串后重试。" }
                }
            }.disabled(input.wrappedValue.isEmpty || busyAccounts.contains(account) || checkingKeys)
        }
    }
}
