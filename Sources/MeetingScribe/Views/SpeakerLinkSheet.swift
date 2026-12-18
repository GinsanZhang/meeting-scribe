import SwiftUI
import MeetingScribeCore

struct SpeakerLinkSheet: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SpeakerLinkPanel(session: session, utterance: utterance, meetingID: meetingID) {
            dismiss()
        }
        .frame(width: 720)
    }
}

struct SpeakerLinkPanel: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    var onDismiss: () -> Void

    @State private var record: MeetingRecord?
    @State private var query = ""
    @State private var selectedContact: UUID?
    @State private var scope = 1
    @State private var selectedUtterances: Set<UUID> = []
    @State private var rememberVoice = false
    @State private var saving = false
    @State private var voiceBusy = false
    @State private var showMatchConfirmation = false
    @State private var showEnrollConfirmation = false
    @State private var voiceMessage = ""
    @State private var remoteCandidates: [RemoteVoiceContactCandidate] = []

    private var group: [Utterance] {
        (record?.utterances ?? [utterance]).filter {
            ($0.originalSpeaker ?? $0.speaker).id == (utterance.originalSpeaker ?? utterance.speaker).id
        }
    }

    private var canLinkGroup: Bool {
        record?.canAssociateSpeakerGroup(for: utterance) ?? true
    }

    private var affected: Int {
        scope == 0 ? 1 : scope == 1 ? group.count : selectedUtterances.count
    }

    private var linkScope: SpeakerLinkScope {
        scope == 0 ? .utterance : scope == 1 ? .meetingSpeaker : .selectedUtterances(selectedUtterances)
    }

    private var selectedContactObject: SpeakerContact? {
        session.speakerContacts.first { $0.id == selectedContact }
    }

    private var clipDurationValid: Bool {
        let duration = utterance.end - utterance.start
        return duration >= 3 && duration <= 30
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Label("关联声纹", systemImage: "waveform")
                    .font(.system(size: 21, weight: .semibold))
                Spacer()
                SecretaryImage().frame(width: 52, height: 38)
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .padding(7)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 10) {
                SpeakerAvatarBadge(speaker: utterance.speaker, size: 24)
                Text(utterance.speaker.name)
                    .font(.system(size: 14.5, weight: .semibold))
                Text("|")
                    .foregroundStyle(.secondary.opacity(0.45))
                Text("\(group.count) 段发言")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(MeetingTheme.apricotTint, in: Capsule())

            VStack(alignment: .leading, spacing: 8) {
                Text("先听一段，确认是谁")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                WaveformPillPlayer(session: session, utterance: utterance, meetingID: meetingID, wide: true)
                    .padding(6)
                    .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(MeetingTheme.cardBorder, lineWidth: 1))
            }

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索或输入新联系人姓名", text: $query)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))

                Button {
                    Task {
                        if let created = await session.createContact(query) {
                            selectedContact = created.id
                            query = ""
                        }
                    }
                } label: {
                    Label("新建联系人", systemImage: "plus.circle")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ScrollView {
                VStack(spacing: 8) {
                    let filtered = session.speakerContacts.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                    if filtered.isEmpty {
                        Text("输入姓名后点击“新建联系人”即可添加。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    ForEach(filtered) { contact in
                        contactRow(contact)
                    }
                }
            }
            .frame(minHeight: 112, maxHeight: 148)

            VStack(alignment: .leading, spacing: 8) {
                Label("应用范围", systemImage: "square.stack.3d.up")
                    .font(.system(size: 13.5, weight: .semibold))
                HStack(spacing: 16) {
                    radioOption(
                        tag: 1,
                        title: "本次会议中该说话人的片段",
                        disabled: !canLinkGroup
                    )
                    radioOption(tag: 0, title: "仅当前片段", disabled: false)
                }
                if !canLinkGroup {
                    Text("这组发言可能包含多个人，请逐段确认或选择片段拆分。")
                        .font(.caption)
                        .foregroundStyle(MeetingTheme.apricot)
                }
                if scope == 2 {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(group) { speech in
                                Toggle("\(formatTime(speech.start)) · \(speech.text)", isOn: Binding(
                                    get: { selectedUtterances.contains(speech.id) },
                                    set: { checked in
                                        if checked { selectedUtterances.insert(speech.id) } else { selectedUtterances.remove(speech.id) }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.caption)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: 105)
                    .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Toggle("记住此人的声纹，用于下次识别", isOn: $rememberVoice)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 13))
                        .disabled(voiceBusy || selectedContact == nil || !clipDurationValid)
                    Spacer()
                    Button {
                        showMatchConfirmation = true
                    } label: {
                        Label("查找声纹候选", systemImage: "play.fill")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(MeetingTheme.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(MeetingTheme.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(voiceBusy || !clipDurationValid)
                    if voiceBusy { ProgressView().controlSize(.small) }
                }
                Text("实验性在线功能：需腾讯云配置和 3–30 秒单人清晰语音，仅在确认后发送当前片段。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !voiceMessage.isEmpty {
                    Text(voiceMessage).font(.caption).foregroundStyle(.secondary)
                }
            }

            if let contact = selectedContactObject {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(MeetingTheme.teal)
                    Text("确认后：\(utterance.speaker.name) → \(contact.name) · 更新 \(affected) 段")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 10))
            }

            HStack(spacing: 12) {
                Button {
                    scope = scope == 2 ? (canLinkGroup ? 1 : 0) : 2
                } label: {
                    Label(scope == 2 ? "返回常规范围" : "不是同一个人？拆分片段", systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()
                if saving { ProgressView().controlSize(.small) }

                Button("取消") { onDismiss() }
                    .buttonStyle(.bordered)

                Button {
                    confirmAssociation()
                } label: {
                    Text("确认关联")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(
                            (selectedContact != nil && affected > 0 && !saving) ? MeetingTheme.teal : MeetingTheme.teal.opacity(0.4),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                }
                .buttonStyle(.plain)
                .disabled(selectedContact == nil || affected == 0 || saving)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MeetingTheme.paper)
        .task {
            record = try? await session.meeting(meetingID)
            selectedUtterances = [utterance.id]
            if record?.canAssociateSpeakerGroup(for: utterance) == false {
                scope = 0
            }
            await session.refreshContacts()
            await session.loadWaveform(utterance, in: meetingID)
        }
        .confirmationDialog("将当前语音片段发送至腾讯云查找已保存声纹？可能产生服务费用。", isPresented: $showMatchConfirmation) {
            Button("发送并查找") {
                voiceBusy = true
                voiceMessage = ""
                remoteCandidates = []
                Task {
                    do {
                        remoteCandidates = try await session.matchRemoteVoice(utterance, meetingID: meetingID)
                        if remoteCandidates.isEmpty { voiceMessage = "没有可确认的候选。" }
                    } catch {
                        voiceMessage = "声纹查找失败：\(error.localizedDescription)"
                    }
                    voiceBusy = false
                }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("将当前语音片段和所选联系人名称发送至腾讯云注册声纹？云端会保存声纹，可能产生费用。", isPresented: $showEnrollConfirmation) {
            Button("发送并记住") {
                Task { await performAssociation(enrollVoice: true) }
            }
            Button("仅保存本次关联") {
                Task { await performAssociation(enrollVoice: false) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func contactRow(_ contact: SpeakerContact) -> some View {
        let selected = selectedContact == contact.id
        let isCandidate = remoteCandidates.contains { $0.contact.id == contact.id }
        let hasRemoteVoice = session.remoteVoices.contains { $0.contactID == contact.id }
        let avatarSpeaker = SpeakerIdentity(id: contact.id.uuidString, name: contact.name)

        return Button {
            selectedContact = contact.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "record.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? MeetingTheme.teal : Color.secondary.opacity(0.6))
                SpeakerAvatarBadge(speaker: avatarSpeaker, size: 28)
                Text(contact.name)
                    .font(.system(size: 14, weight: .semibold))
                if isCandidate {
                    Text("推荐匹配 · 待你确认")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MeetingTheme.teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MeetingTheme.tealTint, in: Capsule())
                }
                Spacer()
                if hasRemoteVoice {
                    Text("已存声纹参考")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.04), in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? MeetingTheme.teal : MeetingTheme.cardBorder, lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func radioOption(tag: Int, title: String, disabled: Bool) -> some View {
        let selected = scope == tag
        return Button {
            scope = tag
        } label: {
            HStack(spacing: 7) {
                Image(systemName: selected ? "record.circle.fill" : "circle")
                    .foregroundStyle(selected ? MeetingTheme.teal : .secondary)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(disabled ? .tertiary : .primary)
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func confirmAssociation() {
        if rememberVoice && clipDurationValid {
            showEnrollConfirmation = true
        } else {
            Task { await performAssociation(enrollVoice: false) }
        }
    }

    private func performAssociation(enrollVoice: Bool) async {
        guard let selectedContact else { return }
        saving = true
        if enrollVoice {
            voiceBusy = true
            do {
                try await session.enrollRemoteVoice(utterance, meetingID: meetingID, contactID: selectedContact)
            } catch {
                voiceMessage = "声纹未完成登记：\(error.localizedDescription)"
            }
            voiceBusy = false
        }
        let success = await session.associateSpeaker(
            meetingID: meetingID,
            utteranceID: utterance.id,
            contactID: selectedContact,
            scope: linkScope
        )
        saving = false
        if success { onDismiss() }
    }
}
