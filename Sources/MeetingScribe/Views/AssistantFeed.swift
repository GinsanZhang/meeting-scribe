import SwiftUI
import MeetingScribeCore

struct AssistantFeed: View {
    @ObservedObject var session: MeetingSession
    @Binding var showingControls: Bool
    var openKnowledge: () -> Void
    var onLocateUtterance: ((UUID) -> Void)? = nil
    @EnvironmentObject private var drawer: WorkspaceDrawerController
    @State private var question = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("问题与建议")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                Spacer()
                Button { showingControls.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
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

                Button {
                    Task { await session.setSuggestionsPaused(!session.assistantState.suggestionsPaused) }
                } label: {
                    Text(session.assistantState.suggestionsPaused ? "恢复建议" : "暂停建议")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(session.assistantState.suggestionsPaused ? MeetingTheme.teal : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.045), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(session.record == nil)
            }

            if let issue = session.assistantState.issue {
                VStack(alignment: .leading, spacing: 6) {
                    Text("上次自动整理未完成：\(issue)")
                        .font(.caption)
                        .foregroundStyle(MeetingTheme.apricot)
                    Button("重试整理") { session.generateSummary() }
                        .font(.caption)
                        .buttonStyle(.link)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MeetingTheme.apricotTint, in: RoundedRectangle(cornerRadius: 10))
            }

            if let note = session.assistantState.contextNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    let visible = visibleAssistance
                    if visible.isEmpty && session.assistantState.conversation.isEmpty {
                        Text(session.assistantState.suggestionsPaused ? "建议已暂停，录制与实时纪要继续。" : "我会留意明确的问题和重要分歧，准备好依据再提醒你。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                            .padding(.vertical, 10)
                    }
                    ForEach(visible) { card in
                        assistanceCardView(card)
                    }
                    ForEach(session.assistantState.conversation) { answer in
                        conversationCardView(answer)
                    }
                    if session.isAsking {
                        HStack(alignment: .top, spacing: 10) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("正在回答：\(session.pendingQuestion)")
                                    .font(.caption.weight(.medium))
                                Text("服务响应较慢时可取消，超时后可重新提问。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("取消") { session.cancelQuestion() }
                                .font(.caption)
                                .buttonStyle(.bordered)
                        }
                        .padding(12)
                        .background(MeetingTheme.tealTint.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }

            knowledgeScopeButton

            if let id = session.questionUtteranceID,
               let record = session.record,
               let speech = record.speechEvidence(for: id).utterance {
                HStack(spacing: 6) {
                    Image(systemName: "quote.opening")
                        .font(.caption2)
                        .foregroundStyle(MeetingTheme.teal)
                    Text("引用 \(formatTime(speech.start)) · \(speech.speaker.name)\(record.speechEvidence(for: id).status == .superseded ? " · 旧版本" : "")")
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button { session.questionUtteranceID = nil } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消引用")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 8))
            }

            composerBox
        }
    }

    @ViewBuilder
    private func assistanceCardView(_ card: AssistanceCard) -> some View {
        switch card.kind {
        case .question:
            questionCard(card)
        case .reminder:
            reminderCard(card)
        case .followUp:
            followUpCard(card)
        }
    }

    private func questionCard(_ card: AssistanceCard) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Label("会议问题 · 自动识别", systemImage: "questionmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(MeetingTheme.tealTint, in: Capsule())
                if card.priority == .important {
                    Label("重要", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MeetingTheme.apricot)
                        .accessibilityLabel("重要事项")
                }
                Spacer()
                if card.status == .preparing { ProgressView().controlSize(.mini) }
                Text(statusText(card.status))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(card.question)
                .font(.system(size: 15, weight: .semibold))
            Text(card.text)
                .font(.system(size: 13.5))
                .lineSpacing(4)
                .textSelection(.enabled)

            if let note = card.contextNote {
                Text("本轮参考范围已缩小")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(note)
                    .accessibilityLabel(note)
            }

            HStack(spacing: 8) {
                Button {
                    openEvidence(for: card)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                        Text(primarySourceLabel(for: card))
                            .lineLimit(1)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("依据")

                Spacer(minLength: 4)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(card.text, forType: .string)
                } label: {
                    Label("复制建议", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制")
            }

            if card.status == .failed || card.status == .stale || card.status == .insufficientEvidence {
                HStack(spacing: 12) {
                    Button("重新准备") { session.retryAssistance(card.id) }
                        .disabled(session.assistantState.suggestionsPaused || !session.assistantState.preferences.questionsEnabled)
                    Spacer()
                    Button("忽略") { Task { await session.dismissAssistance(card.id) } }
                }
                .font(.caption)
                .buttonStyle(.link)
            } else {
                HStack {
                    Spacer()
                    Button("忽略") { Task { await session.dismissAssistance(card.id) } }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MeetingTheme.cardBorder, lineWidth: 1))
    }

    private func reminderCard(_ card: AssistanceCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("主动提醒", systemImage: "bell")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MeetingTheme.apricot)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(MeetingTheme.apricotTint, in: Capsule())
                if card.priority == .important {
                    Label("重要", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MeetingTheme.apricot)
                        .accessibilityLabel("重要事项")
                }
                Spacer()
                if card.status == .preparing { ProgressView().controlSize(.mini) }
            }

            Text(card.question)
                .font(.system(size: 14.5, weight: .semibold))
            Text(card.text)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .lineSpacing(4)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Button("忽略") { Task { await session.dismissAssistance(card.id) } }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                Spacer()
                Button {
                    openEvidence(for: card)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                        Text("查看依据")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("依据")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MeetingTheme.cardBorder, lineWidth: 1))
    }

    private func followUpCard(_ card: AssistanceCard) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("建议你追问", systemImage: "sparkle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.85), in: Capsule())
                Spacer()
                if !card.utteranceIDs.isEmpty || !card.knowledge.isEmpty {
                    Button("依据") { openEvidence(for: card) }
                        .font(.caption)
                        .buttonStyle(.link)
                }
            }

            Text(card.question)
                .font(.system(size: 14.5, weight: .semibold))
            if !card.text.isEmpty && card.text != card.question {
                Text(card.text)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
            }

            HStack(spacing: 8) {
                Spacer()
                Button {
                    Task { await session.markAsked(card.id) }
                } label: {
                    Label(card.isAsked ? "已问 · 尚待回答" : "标记已问", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MeetingTheme.teal)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.teal.opacity(0.24), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(card.isAsked)

                Button {
                    Task { await session.dismissAssistance(card.id) }
                } label: {
                    Label("忽略", systemImage: "xmark")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MeetingTheme.tealTint.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MeetingTheme.teal.opacity(0.16), lineWidth: 1))
    }

    private var visibleAssistance: [AssistanceCard] {
        session.assistantState.assistance
            .filter { !$0.isDismissed }
            .sorted { left, right in
                (left.priority == .important ? 0 : 1) < (right.priority == .important ? 0 : 1)
            }
    }

    private func conversationCardView(_ answer: AssistantExchange) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("你问 · \(answer.question)")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text(answer.status == .ready ? "有据可查" : answer.status == .insufficientEvidence ? "依据不足" : answer.status == .cancelled ? "已取消" : answer.status == .failed ? "请求失败" : answer.status == .stale ? "需要更新" : "准备中")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(answer.text.isEmpty ? "正在准备答案…" : answer.text)
                .font(.system(size: 13.5))
                .lineSpacing(4)
                .textSelection(.enabled)
            if let note = answer.contextNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("依据") {
                    guard let record = session.record else { return }
                    drawer.openEvidence(
                        record: record,
                        selection: EvidenceSelection(
                            utteranceIDs: answer.utteranceIDs,
                            knowledge: answer.knowledge,
                            sourceTexts: answer.sourceTexts ?? [:],
                            focusText: answer.text
                        ),
                        onLocate: onLocateUtterance
                    )
                }
                Spacer()
                Button("重新提问") { session.ask(answer.question) }
            }
            .font(.caption)
            .buttonStyle(.link)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MeetingTheme.tealTint.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.teal.opacity(0.16), lineWidth: 1))
    }

    private var knowledgeScopeButton: some View {
        Button(action: openKnowledge) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 12))
                    .foregroundStyle(MeetingTheme.teal)
                Text(knowledgeScopeLabel)
                    .font(.system(size: 12.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(MeetingTheme.cardBackground, in: Capsule())
            .overlay(Capsule().stroke(MeetingTheme.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var knowledgeScopeLabel: String {
        if let projectID = session.selectedProjectID,
           let project = session.knowledgeProjects.first(where: { $0.id == projectID }) {
            return "知识库 · \(project.name)（\(session.selectedKnowledgeDocumentCount) 份）"
        }
        return "知识库 · 已选 \(session.selectedKnowledgeDocumentCount) 份"
    }

    private var composerBox: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                if let utterances = session.record?.utterances.suffix(8).reversed(), !utterances.isEmpty {
                    ForEach(Array(utterances)) { speech in
                        Button("\(formatTime(speech.start)) \(speech.speaker.name)：\(speech.text.prefix(24))") {
                            session.questionUtteranceID = speech.id
                        }
                    }
                    if session.questionUtteranceID != nil {
                        Divider()
                        Button("清除引用") { session.questionUtteranceID = nil }
                    }
                } else {
                    Text("暂无可引用的会议发言")
                }
            } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 15))
                    .foregroundStyle(session.questionUtteranceID == nil ? Color.secondary : MeetingTheme.teal)
                    .frame(width: 28, height: 30)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("引用会议原话")

            TextField("也可以直接问我…", text: $question, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .padding(.vertical, 5)
                .onSubmit { submit() }

            Button { submit() } label: {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 32)
                    .background(
                        (session.record != nil && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            ? MeetingTheme.teal
                            : MeetingTheme.teal.opacity(0.42),
                        in: RoundedRectangle(cornerRadius: 9)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("发送给秘书")
            .disabled(session.record == nil || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.teal.opacity(0.32), lineWidth: 1))
    }

    private func openEvidence(for card: AssistanceCard) {
        guard let record = session.record else { return }
        drawer.openEvidence(
            record: record,
            selection: EvidenceSelection(
                utteranceIDs: card.utteranceIDs,
                knowledge: card.knowledge,
                sourceTexts: card.sourceTexts ?? [:],
                focusText: card.text,
                interpretation: card.kind == .reminder ? card.text : nil,
                cardID: card.id
            ),
            onLocate: onLocateUtterance,
            onMarkIrrelevant: { cardID in
                Task { await session.dismissAssistance(cardID) }
            }
        )
    }

    private func primarySourceLabel(for card: AssistanceCard) -> String {
        if let first = card.knowledge.first {
            return "\(first.title) · 查看"
        }
        if let firstID = card.utteranceIDs.first,
           let speech = session.record?.speechEvidence(for: firstID).utterance {
            return "\(speech.speaker.name) · \(formatTime(speech.start))"
        }
        return "查看依据"
    }

    private func statusText(_ status: AssistanceStatus) -> String {
        switch status {
        case .preparing: "正在准备"
        case .failed: "准备失败"
        case .ready: "已就绪"
        case .resolved: "现场已回答"
        case .stale: "需要更新"
        case .insufficientEvidence: "依据不足"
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
    var onLocateUtterance: ((UUID) -> Void)? = nil
    @EnvironmentObject private var drawer: WorkspaceDrawerController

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
                    HStack {
                        Text(answerStatusLabel(answer.status))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("依据") {
                            drawer.openEvidence(
                                record: record,
                                selection: EvidenceSelection(
                                    utteranceIDs: answer.utteranceIDs,
                                    knowledge: answer.knowledge,
                                    sourceTexts: answer.sourceTexts ?? [:],
                                    focusText: answer.text
                                ),
                                onLocate: onLocateUtterance
                            )
                        }
                        .font(.caption)
                        .buttonStyle(.link)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MeetingTheme.tealTint.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("会中问答：\(answer.question)。\(answer.text.isEmpty ? "尚未生成答案" : answer.text)。状态：\(answerStatusLabel(answer.status))")
            }
            ForEach(state.assistance) { card in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(assistanceKindLabel(card.kind))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(card.kind == .reminder ? MeetingTheme.apricot : MeetingTheme.teal)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((card.kind == .reminder ? MeetingTheme.apricotTint : MeetingTheme.tealTint), in: Capsule())
                        Spacer()
                        Text(assistanceStatusLabel(card.status))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(card.question).font(.callout.weight(.semibold))
                    Text(card.text).font(.callout).textSelection(.enabled)
                    HStack {
                        Button("依据") {
                            drawer.openEvidence(
                                record: record,
                                selection: EvidenceSelection(
                                    utteranceIDs: card.utteranceIDs,
                                    knowledge: card.knowledge,
                                    sourceTexts: card.sourceTexts ?? [:],
                                    focusText: card.text
                                ),
                                onLocate: onLocateUtterance
                            )
                        }
                        .font(.caption)
                        .buttonStyle(.link)
                        Spacer()
                        if card.isDismissed || card.isAsked {
                            Text([card.isDismissed ? "已忽略" : nil, card.isAsked ? "已问，尚待回答" : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(assistanceKindLabel(card.kind))：\(card.question)。\(card.text)。状态：\(assistanceStatusLabel(card.status))")
            }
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
