import SwiftUI
import MeetingScribeCore

struct SpeakerLinkSheet: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    @State private var record: MeetingRecord?
    @State private var query = ""
    @State private var selectedContact: UUID?
    @State private var scope = 1
    @State private var selectedUtterances: Set<UUID> = []
    @State private var saving = false
    @State private var rememberVoice = false
    @State private var voiceNotice: String?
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
            if let candidate = session.voiceCandidates[utterance.id] {
                Button("声纹候选：\(candidate.contact.name) · 选中后仍需确认关联") { selectedContact = candidate.contact.id }.buttonStyle(.link)
            }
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
                Text("本次会议的同一分组").tag(1)
                Text("选择片段拆分").tag(2)
            }.pickerStyle(.segmented)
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
            Toggle("记住这段声纹，供后续会议推荐（保存在本机）", isOn: $rememberVoice).toggleStyle(.checkbox)
            if let voiceNotice { Text(voiceNotice).font(.caption).foregroundStyle(.orange) }
            HStack {
                Text("将更新 \(affected) 段发言及相关待办的显示身份。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("确认关联") {
                    guard let selectedContact else { return }
                    saving = true
                    Task {
                        if rememberVoice {
                            let remembered = await session.rememberVoice(utterance, meetingID: meetingID, contactID: selectedContact)
                            if !remembered {
                                saving = false
                                voiceNotice = "这段声音暂不适合记忆。可以换一段，或取消勾选后只关联身份。"
                                return
                            }
                        }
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
            await session.prepareVoiceCandidate(utterance, meetingID: meetingID)
        }
    }
}
