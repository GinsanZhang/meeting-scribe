import SwiftUI
import MeetingScribeCore

struct SpeakerLinkSheet: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    @State private var record: MeetingRecord?
    @State private var query = ""
    @State private var selectedContact: UUID?
    @State private var scope = 0
    @State private var selectedUtterances: Set<UUID> = []
    @State private var saving = false
    @State private var voiceBusy = false
    @State private var showMatchConfirmation = false
    @State private var showEnrollConfirmation = false
    @State private var voiceMessage = ""
    @State private var remoteCandidates: [RemoteVoiceContactCandidate] = []
    @Environment(\.dismiss) private var dismiss

    private var group: [Utterance] {
        (record?.utterances ?? [utterance]).filter { ($0.originalSpeaker ?? $0.speaker).id == (utterance.originalSpeaker ?? utterance.speaker).id }
    }
    private var affected: Int { scope == 0 ? 1 : scope == 1 ? group.count : selectedUtterances.count }
    private var linkScope: SpeakerLinkScope { scope == 0 ? .utterance : scope == 1 ? .meetingSpeaker : .selectedUtterances(selectedUtterances) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text("关联说话人").font(.title2.bold()); Spacer(); Button("取消") { dismiss() }.keyboardShortcut(.cancelAction) }
            Text("先听一下，再确认是谁。关联只改变显示身份，原始录音会保留。").font(.callout).foregroundStyle(.secondary)
            SpeechSnippetRow(session: session, utterance: utterance, meetingID: meetingID, allowsAssociation: false)
            HStack {
                TextField("搜索或新建联系人", text: $query).textFieldStyle(.roundedBorder)
                Button("新建") { Task { selectedContact = await session.createContact(query)?.id } }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.speakerContacts.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { contact in
                        Button { selectedContact = contact.id } label: {
                            HStack { Image(systemName: selectedContact == contact.id ? "checkmark.circle.fill" : "circle"); Text(contact.name); Spacer() }.padding(9)
                        }.buttonStyle(.plain).background(selectedContact == contact.id ? .teal.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }.frame(height: 100)
            Picker("应用范围", selection: $scope) {
                Text("当前片段").tag(0)
                Text("本次会议的同一分组").tag(1).disabled(record?.canAssociateSpeakerGroup(for: utterance) != true)
                Text("选择片段拆分").tag(2)
            }.pickerStyle(.segmented)
            if record?.canAssociateSpeakerGroup(for: utterance) == false {
                Text("这组发言可能包含多个人，请逐段确认身份。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if scope == 2 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(group) { speech in
                            Toggle("\(formatTime(speech.start)) · \(speech.text)", isOn: Binding(get: { selectedUtterances.contains(speech.id) }, set: { checked in
                                if checked { selectedUtterances.insert(speech.id) } else { selectedUtterances.remove(speech.id) }
                            })).toggleStyle(.checkbox)
                        }
                    }
                }.frame(maxHeight: 120)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("查找声纹候选") { showMatchConfirmation = true }
                        .disabled(voiceBusy || utterance.end - utterance.start < 3 || utterance.end - utterance.start > 30)
                    Button("记住这段声纹") { showEnrollConfirmation = true }
                        .disabled(voiceBusy || selectedContact == nil || utterance.end - utterance.start < 3 || utterance.end - utterance.start > 30)
                    if voiceBusy { ProgressView().controlSize(.small) }
                }
                Text("实验性在线功能：需腾讯云配置和 3–30 秒单人清晰语音。仅在确认后发送当前片段；候选需人工核对。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(remoteCandidates, id: \.contact.id) { candidate in
                    Button { selectedContact = candidate.contact.id } label: {
                        Text("候选：\(candidate.contact.name) · 匹配分 \(candidate.score, specifier: "%.1f") · 点击选择")
                    }.buttonStyle(.link)
                }
                if !voiceMessage.isEmpty { Text(voiceMessage).font(.caption).foregroundStyle(.secondary) }
            }
            HStack {
                Text("将更新 \(affected) 段发言及相关待办的显示身份。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("确认关联") {
                    guard let selectedContact else { return }
                    saving = true
                    Task {
                        let success = await session.associateSpeaker(meetingID: meetingID, utteranceID: utterance.id, contactID: selectedContact, scope: linkScope)
                        saving = false
                        if success { dismiss() }
                    }
                }.buttonStyle(.borderedProminent).disabled(selectedContact == nil || affected == 0 || saving).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 650)
        .task {
            record = try? await session.meeting(meetingID)
            selectedUtterances = [utterance.id]
            await session.refreshContacts()
        }
        .confirmationDialog("将当前语音片段发送至腾讯云查找已保存声纹？可能产生服务费用。", isPresented: $showMatchConfirmation) {
            Button("发送并查找") {
                voiceBusy = true; voiceMessage = ""; remoteCandidates = []
                Task {
                    do {
                        remoteCandidates = try await session.matchRemoteVoice(utterance, meetingID: meetingID)
                        if remoteCandidates.isEmpty { voiceMessage = "没有可确认的候选。" }
                    } catch { voiceMessage = "声纹查找失败：\(error.localizedDescription)" }
                    voiceBusy = false
                }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("将当前语音片段和所选联系人名称发送至腾讯云注册声纹？云端会保存声纹，可能产生费用。", isPresented: $showEnrollConfirmation) {
            Button("发送并记住") {
                guard let selectedContact else { return }
                voiceBusy = true; voiceMessage = ""
                Task {
                    do {
                        try await session.enrollRemoteVoice(utterance, meetingID: meetingID, contactID: selectedContact)
                        voiceMessage = "声纹已提交并保存，后续候选仍需确认。"
                    } catch { voiceMessage = "声纹操作未完成：\(error.localizedDescription)" }
                    voiceBusy = false
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}
