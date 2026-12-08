import SwiftUI
import MeetingScribeCore

struct AssistantFeed: View {
    @ObservedObject var session: MeetingSession
    @Binding var showingControls: Bool
    var openKnowledge: () -> Void
    @State private var question = ""
    @State private var evidence: EvidenceSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("问题与建议").font(.system(size: 14, weight: .semibold)).foregroundStyle(.teal)
                Spacer()
                Button { showingControls.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityLabel("调整自主辅助")
                .accessibilityValue(showingControls ? "已展开" : "已收起")
                .popover(isPresented: $showingControls, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("自主纪要", isOn: $session.autonomousMinutesEnabled)
                        Toggle("自动问题与回答", isOn: $session.automaticQuestionsEnabled)
                        Toggle("提醒与追问", isOn: $session.remindersEnabled)
                        Divider()
                        Toggle("降低打扰", isOn: $session.lessDistraction)
                    }
                    .padding(14)
                    .frame(width: 220)
                }
                Button(session.assistantState.suggestionsPaused ? "恢复建议" : "暂停建议") {
                    Task { await session.setSuggestionsPaused(!session.assistantState.suggestionsPaused) }
                }.font(.caption).buttonStyle(.link).disabled(session.record == nil)
            }
            if let issue = session.assistantState.issue {
                VStack(alignment: .leading, spacing: 6) {
                    Text("上次自动整理未完成：\(issue)").font(.caption).foregroundStyle(.orange)
                    Button("重试整理") { session.generateSummary() }.font(.caption).buttonStyle(.link)
                }
            }
            if let note = session.assistantState.contextNote { Text(note).font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    let visible = session.assistantState.assistance
                        .filter { !$0.isDismissed }
                        .sorted { left, right in
                            (left.priority == .important ? 0 : 1) < (right.priority == .important ? 0 : 1)
                        }
                    if visible.isEmpty && session.assistantState.conversation.isEmpty {
                        Text(session.assistantState.suggestionsPaused ? "建议已暂停，录制与实时纪要继续。" : "我会留意明确的问题和重要分歧，准备好依据再提醒你。")
                            .font(.callout).foregroundStyle(.secondary).lineSpacing(4).padding(.vertical, 10)
                    }
                    ForEach(visible) { card in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Label(card.kind == .question ? "会议问题 · 自动识别" : card.kind == .reminder ? "主动提醒" : "建议你追问",
                                      systemImage: card.kind == .question ? "bubble.left.and.bubble.right" : card.kind == .reminder ? "bell" : "sparkle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(card.kind == .reminder ? Color.orange : Color.teal)
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background((card.kind == .reminder ? Color.orange : Color.teal).opacity(0.09), in: Capsule())
                                if card.priority == .important {
                                    Label("重要", systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.orange)
                                        .accessibilityLabel("重要事项")
                                }
                                Spacer()
                                if card.status == .preparing { ProgressView().controlSize(.small) }
                                Text(card.status == .preparing ? "正在准备" : card.status == .failed ? "准备失败" : card.status == .ready ? "已就绪" : card.status == .resolved ? "现场已回答" : card.status == .stale ? "需要更新" : "依据不足").font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(card.question).font(.system(size: 14, weight: .semibold))
                            Text(card.text).font(.callout).lineSpacing(4).textSelection(.enabled)
                            if let note = card.contextNote { Text("本轮参考范围已缩小").font(.caption).foregroundStyle(.secondary).help(note).accessibilityLabel(note) }
                            HStack {
                                Button("依据") { evidence = EvidenceSelection(utteranceIDs: card.utteranceIDs, knowledge: card.knowledge, sourceTexts: card.sourceTexts ?? [:], focusText: card.text) }
                                Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(card.text, forType: .string) }
                                Spacer()
                                if card.kind == .followUp {
                                    Button(card.isAsked ? "已问 · 尚待回答" : "标记已问") { Task { await session.markAsked(card.id) } }.disabled(card.isAsked)
                                }
                                Button("忽略") { Task { await session.dismissAssistance(card.id) } }
                                if card.kind == .question, card.status == .failed || card.status == .stale || card.status == .insufficientEvidence {
                                    Button("重新准备") { session.retryAssistance(card.id) }
                                        .disabled(session.assistantState.suggestionsPaused || !session.assistantState.preferences.questionsEnabled)
                                }
                            }.font(.caption).buttonStyle(.link)
                        }
                        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.06)))
                    }
                    ForEach(session.assistantState.conversation) { answer in
                        VStack(alignment: .leading, spacing: 9) {
                            Text("你问 · \(answer.question)").font(.system(size: 13, weight: .semibold))
                            Text(answer.text.isEmpty ? "正在准备答案…" : answer.text).font(.callout).textSelection(.enabled)
                            if let note = answer.contextNote { Text(note).font(.caption).foregroundStyle(.secondary) }
                            Text(answer.status == .ready ? "有据可查" : answer.status == .insufficientEvidence ? "依据不足" : answer.status == .cancelled ? "已取消" : answer.status == .failed ? "请求失败" : answer.status == .stale ? "会议原话或参考资料已变化，请重新提问" : "准备中")
                                .font(.caption2).foregroundStyle(.secondary)
                            HStack {
                                Button("依据") { evidence = EvidenceSelection(utteranceIDs: answer.utteranceIDs, knowledge: answer.knowledge, sourceTexts: answer.sourceTexts ?? [:], focusText: answer.text) }
                                Spacer()
                                Button("重新提问") { session.ask(answer.question) }
                            }.font(.caption).buttonStyle(.link)
                        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).background(.teal.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                    }
                    if session.isAsking {
                        HStack(alignment: .top) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("正在回答：\(session.pendingQuestion)")
                                Text("服务响应较慢时可取消，超时后可重新提问。")
                                    .foregroundStyle(.secondary)
                            }.font(.caption)
                            Spacer()
                            Button("取消") { session.cancelQuestion() }.font(.caption)
                        }
                    }
                }
            }
            Button(action: openKnowledge) {
                HStack {
                    Label("知识库 · 已选 \(session.selectedKnowledgeDocumentCount) 份", systemImage: "square.stack.3d.up")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }.padding(.horizontal, 12).padding(.vertical, 9)
            }
            .font(.caption.weight(.medium)).buttonStyle(.plain)
            .background(Color.teal.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            HStack(alignment: .bottom, spacing: 7) {
                TextField("问问秘书…", text: $question, axis: .vertical).lineLimit(1...4)
                    .textFieldStyle(.plain).onSubmit { submit() }
                Button { submit() } label: {
                    Image(systemName: "paperplane.fill").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 34, height: 32)
                        .background(Color.teal, in: RoundedRectangle(cornerRadius: 9))
                }
                    .buttonStyle(.plain).accessibilityLabel("发送给秘书")
                    .disabled(session.record == nil || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(10).background(.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.teal.opacity(0.35)))
            if let id = session.questionUtteranceID, let record = session.record, let speech = record.speechEvidence(for: id).utterance {
                HStack { Text("引用 \(formatTime(speech.start)) · \(speech.speaker.name)\(record.speechEvidence(for: id).status == .superseded ? " · 旧版本" : "")").font(.caption); Spacer(); Button("取消引用") { session.questionUtteranceID = nil }.font(.caption).buttonStyle(.link) }
            }
        }
        .sheet(item: $evidence) { selection in
            if let record = session.record { EvidenceSheet(session: session, record: record, selection: selection) }
        }
    }

    private func submit() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, session.record != nil else { return }
        session.ask(text, selectedUtteranceID: session.questionUtteranceID)
        session.questionUtteranceID = nil
        question = ""
    }
}

/// Read-only assistant history shown beside an archived meeting. Live controls
/// stay in `AssistantFeed`; reopening a meeting must still expose what the
/// secretary noticed and answered without starting new inference.
struct ArchivedAssistantSummary: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    let state: AssistantState
    @State private var evidence: EvidenceSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let contextNote = state.contextNote, !contextNote.isEmpty {
                Text(contextNote).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(state.conversation) { answer in
                VStack(alignment: .leading, spacing: 6) {
                    Text("你问 · \(answer.question)")
                        .font(.callout.weight(.semibold))
                    Text(answer.text.isEmpty ? "尚未生成答案" : answer.text)
                        .font(.callout)
                        .textSelection(.enabled)
                    Text(answerStatusLabel(answer.status))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("依据") {
                        evidence = EvidenceSelection(
                            utteranceIDs: answer.utteranceIDs,
                            knowledge: answer.knowledge,
                            sourceTexts: answer.sourceTexts ?? [:],
                            focusText: answer.text
                        )
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.teal.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("会中问答：\(answer.question)。\(answer.text.isEmpty ? "尚未生成答案" : answer.text)。状态：\(answerStatusLabel(answer.status))")
            }
            ForEach(state.assistance) { card in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(assistanceKindLabel(card.kind))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.teal)
                        Spacer()
                        Text(assistanceStatusLabel(card.status))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(card.question).font(.callout.weight(.semibold))
                    Text(card.text).font(.callout).textSelection(.enabled)
                    Button("依据") {
                        evidence = EvidenceSelection(
                            utteranceIDs: card.utteranceIDs,
                            knowledge: card.knowledge,
                            sourceTexts: card.sourceTexts ?? [:],
                            focusText: card.text
                        )
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                    if card.isDismissed || card.isAsked {
                        Text([card.isDismissed ? "已忽略" : nil, card.isAsked ? "已问，尚待回答" : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(assistanceKindLabel(card.kind))：\(card.question)。\(card.text)。状态：\(assistanceStatusLabel(card.status))")
            }
        }
        .sheet(item: $evidence) { selection in
            EvidenceSheet(session: session, record: record, selection: selection)
        }
    }

    private func assistanceKindLabel(_ kind: AssistanceKind) -> String {
        switch kind {
        case .question: "会议问题"
        case .reminder: "提醒"
        case .followUp: "建议追问"
        }
    }

    private func assistanceStatusLabel(_ status: AssistanceStatus) -> String {
        switch status {
        case .preparing: "正在准备"
        case .ready: "已就绪"
        case .insufficientEvidence: "依据不足"
        case .resolved: "现场已回答"
        case .stale: "需要更新"
        case .failed: "准备失败"
        }
    }

    private func answerStatusLabel(_ status: AnswerStatus) -> String {
        switch status {
        case .preparing: "正在准备"
        case .ready: "已就绪"
        case .insufficientEvidence: "依据不足"
        case .failed: "请求失败"
        case .cancelled: "已取消"
        case .stale: "需要更新"
        }
    }
}
