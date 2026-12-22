import Foundation

public enum NoteKind: String, Codable, CaseIterable, Sendable {
    case topic, decision, action, openQuestion
}

public struct NoteProposal: Codable, Equatable, Sendable {
    public var id: UUID?
    public var kind: NoteKind
    public var text: String
    public var utteranceIDs: [UUID]
    public var ownerUtteranceID: UUID?
    public var due: String?

    public init(id: UUID? = nil, kind: NoteKind, text: String, utteranceIDs: [UUID], ownerUtteranceID: UUID? = nil, due: String? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.utteranceIDs = utteranceIDs
        self.ownerUtteranceID = ownerUtteranceID
        self.due = due
    }
}

public struct NoteRevision: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let changedAt: Date
    public let kind: NoteKind
    public let text: String
    public let utteranceIDs: [UUID]
    public let ownerUtteranceID: UUID?
    public let due: String?
    public let isConfirmed: Bool
    public let isCompleted: Bool
    public let sourceTexts: [UUID: String]?
}

public struct AssistantNote: Identifiable, Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case id, kind, text, utteranceIDs, isUserEdited, proposedUpdate, revisions, revisionHistory, ownerUtteranceID, due, isConfirmed, isCompleted, needsReview, sourceTexts
    }
    public let id: UUID
    public var kind: NoteKind
    public var text: String
    public var utteranceIDs: [UUID]
    public var isUserEdited = false
    public var proposedUpdate: NoteProposal?
    public var revisions: [String] = []
    public var revisionHistory: [NoteRevision] = []
    public var ownerUtteranceID: UUID?
    public var due: String?
    public var isConfirmed = false
    public var isCompleted = false
    public var needsReview = false
    public var sourceTexts: [UUID: String]?
}

public struct AssistantOutput: Codable, Sendable {
    public var notes: [NoteProposal]
    public var assistance: [AssistanceProposal]
    public var answer: AnswerProposal?
    public var issue: String?
    public var contextNote: String?
    public var processedUtteranceIDs: Set<UUID>?
    public init(notes: [NoteProposal] = [], assistance: [AssistanceProposal] = [], answer: AnswerProposal? = nil) {
        self.notes = notes
        self.assistance = assistance
        self.answer = answer
    }
}

public enum AssistanceKind: String, Codable, Sendable { case question, reminder, followUp }
public enum AssistanceStatus: String, Codable, Sendable { case preparing, ready, insufficientEvidence, resolved, stale, failed }
public enum AssistancePriority: String, Codable, Sendable { case normal, important }
public enum DistractionLevel: String, Codable, Sendable { case moderate, less }
public struct AssistantPreferences: Codable, Equatable, Sendable {
    public var minutesEnabled: Bool
    public var questionsEnabled: Bool
    public var remindersEnabled: Bool
    public var distraction: DistractionLevel
    public init(minutesEnabled: Bool = true, questionsEnabled: Bool = true, remindersEnabled: Bool = true, distraction: DistractionLevel = .moderate) {
        self.minutesEnabled = minutesEnabled; self.questionsEnabled = questionsEnabled
        self.remindersEnabled = remindersEnabled; self.distraction = distraction
    }
}

public struct AssistanceProposal: Codable, Sendable {
    public var id: UUID?
    public var kind: AssistanceKind
    public var question: String
    public var text: String
    public var status: AssistanceStatus
    public var utteranceIDs: [UUID]
    public var passageIDs: [UUID]
    public var priority: AssistancePriority? = nil

    public init(id: UUID? = nil, kind: AssistanceKind, question: String, text: String,
                status: AssistanceStatus, utteranceIDs: [UUID], passageIDs: [UUID] = [], priority: AssistancePriority? = nil) {
        self.id = id
        self.kind = kind
        self.question = question
        self.text = text
        self.status = status
        self.utteranceIDs = utteranceIDs
        self.passageIDs = passageIDs
        self.priority = priority
    }
}

public struct AssistanceCard: Identifiable, Codable, Sendable {
    private enum CodingKeys: String, CodingKey { case id, kind, question, text, status, utteranceIDs, isDismissed, isAsked, knowledge, sourceTexts, contextNote, priority }
    public let id: UUID
    public var kind: AssistanceKind
    public var question: String
    public var text: String
    public var status: AssistanceStatus
    public var utteranceIDs: [UUID]
    public var priority: AssistancePriority?
    public var isDismissed = false
    public var isAsked = false
    public var knowledge: [KnowledgePassage] = []
    public var sourceTexts: [UUID: String]?
    public var contextNote: String?
}

public struct AssistantContext: Sendable {
    public let meeting: MeetingRecord
    public let notes: [AssistantNote]
    public let assistance: [AssistanceCard]
    public let suggestionsPaused: Bool
    public var question: AssistantQuestion?
    public var knowledge: [KnowledgePassage] = []
    public var preferences = AssistantPreferences()
    public var utteranceIDsToProcess: Set<UUID>?
}

public struct AssistantQuestion: Codable, Sendable {
    public let text: String
    public let selectedUtteranceID: UUID?
    public var selectedUtterance: Utterance? = nil
    public var selectionRequiresReview = false
}

public enum AnswerStatus: String, Codable, Sendable { case preparing, ready, insufficientEvidence, failed, cancelled, stale }
public struct AnswerProposal: Codable, Sendable {
    public var text: String
    public var utteranceIDs: [UUID]
    public var status: AnswerStatus
    public var passageIDs: [UUID]
    public init(text: String, utteranceIDs: [UUID], status: AnswerStatus, passageIDs: [UUID] = []) {
        self.text = text; self.utteranceIDs = utteranceIDs; self.status = status
        self.passageIDs = passageIDs
    }
}

public struct AssistantExchange: Identifiable, Codable, Sendable {
    private enum CodingKeys: String, CodingKey { case id, question, text, status, utteranceIDs, knowledge, sourceTexts, contextNote }
    public let id: UUID
    public var question: String
    public var text: String
    public var status: AnswerStatus
    public var utteranceIDs: [UUID]
    public var knowledge: [KnowledgePassage] = []
    public var sourceTexts: [UUID: String]?
    public var contextNote: String?
}

public protocol AssistantGenerating: Sendable {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput
}

public struct AssistantState: Codable, Sendable {
    private enum CodingKeys: String, CodingKey { case revision, notes, assistance, suggestionsPaused, conversation, knowledgeScope, preferences, updatedAt, issue, contextNote, processedSpeech }
    public var revision: Int = 0
    public var notes: [AssistantNote] = []
    public var assistance: [AssistanceCard] = []
    public var suggestionsPaused = false
    public var conversation: [AssistantExchange] = []
    public var knowledgeScope = KnowledgeScope()
    public var preferences = AssistantPreferences()
    public var updatedAt: Date?
    public var issue: String?
    public var contextNote: String?
    public var processedSpeech: [UUID: String]?
    public init() {}
}

extension AssistantState {
    public init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        notes = try values.decodeIfPresent([AssistantNote].self, forKey: .notes) ?? []
        assistance = try values.decodeIfPresent([AssistanceCard].self, forKey: .assistance) ?? []
        suggestionsPaused = try values.decodeIfPresent(Bool.self, forKey: .suggestionsPaused) ?? false
        conversation = try values.decodeIfPresent([AssistantExchange].self, forKey: .conversation) ?? []
        knowledgeScope = try values.decodeIfPresent(KnowledgeScope.self, forKey: .knowledgeScope) ?? KnowledgeScope()
        preferences = try values.decodeIfPresent(AssistantPreferences.self, forKey: .preferences) ?? AssistantPreferences()
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt)
        issue = try values.decodeIfPresent(String.self, forKey: .issue)
        contextNote = try values.decodeIfPresent(String.self, forKey: .contextNote)
        processedSpeech = try values.decodeIfPresent([UUID: String].self, forKey: .processedSpeech)
    }
}

extension AssistantNote {
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(NoteKind.self, forKey: .kind)
        text = try values.decode(String.self, forKey: .text)
        utteranceIDs = try values.decode([UUID].self, forKey: .utteranceIDs)
        isUserEdited = try values.decodeIfPresent(Bool.self, forKey: .isUserEdited) ?? false
        proposedUpdate = try values.decodeIfPresent(NoteProposal.self, forKey: .proposedUpdate)
        revisions = try values.decodeIfPresent([String].self, forKey: .revisions) ?? []
        revisionHistory = try values.decodeIfPresent([NoteRevision].self, forKey: .revisionHistory) ?? []
        ownerUtteranceID = try values.decodeIfPresent(UUID.self, forKey: .ownerUtteranceID)
        due = try values.decodeIfPresent(String.self, forKey: .due)
        isConfirmed = try values.decodeIfPresent(Bool.self, forKey: .isConfirmed) ?? false
        isCompleted = try values.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        needsReview = try values.decodeIfPresent(Bool.self, forKey: .needsReview) ?? false
        sourceTexts = try values.decodeIfPresent([UUID: String].self, forKey: .sourceTexts)
    }
}

extension AssistanceCard {
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(AssistanceKind.self, forKey: .kind)
        question = try values.decode(String.self, forKey: .question)
        text = try values.decode(String.self, forKey: .text)
        status = try values.decode(AssistanceStatus.self, forKey: .status)
        utteranceIDs = try values.decode([UUID].self, forKey: .utteranceIDs)
        isDismissed = try values.decodeIfPresent(Bool.self, forKey: .isDismissed) ?? false
        isAsked = try values.decodeIfPresent(Bool.self, forKey: .isAsked) ?? false
        knowledge = try values.decodeIfPresent([KnowledgePassage].self, forKey: .knowledge) ?? []
        sourceTexts = try values.decodeIfPresent([UUID: String].self, forKey: .sourceTexts)
        contextNote = try values.decodeIfPresent(String.self, forKey: .contextNote)
        priority = try values.decodeIfPresent(AssistancePriority.self, forKey: .priority)
    }
}

extension AssistantExchange {
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        question = try values.decode(String.self, forKey: .question)
        text = try values.decode(String.self, forKey: .text)
        status = try values.decode(AnswerStatus.self, forKey: .status)
        utteranceIDs = try values.decode([UUID].self, forKey: .utteranceIDs)
        knowledge = try values.decodeIfPresent([KnowledgePassage].self, forKey: .knowledge) ?? []
        sourceTexts = try values.decodeIfPresent([UUID: String].self, forKey: .sourceTexts)
        contextNote = try values.decodeIfPresent(String.self, forKey: .contextNote)
    }
}

/// Autonomous meeting assistance; inference is an external, replaceable boundary.
public actor MeetingAssistant {
    private let model: any AssistantGenerating
    private let knowledgeLibrary: KnowledgeLibrary?
    private var state = AssistantState() {
        didSet { schedulePublication() }
    }
    private var observers: [UUID: AsyncStream<AssistantState>.Continuation] = [:]
    private var publicationScheduled = false
    private var generation = UUID()
    private var questionGeneration = UUID()
    private var latestSpeech: [UUID: String] = [:]
    private var sourceRevision = 0
    private var checkedKnowledgeVersion: Int?

    deinit { for observer in observers.values { observer.finish() } }

    public init(model: any AssistantGenerating, knowledgeLibrary: KnowledgeLibrary? = nil, initialState: AssistantState = AssistantState(), initialMeeting: MeetingRecord? = nil) {
        self.model = model
        self.knowledgeLibrary = knowledgeLibrary
        var restored = initialState
        for index in restored.conversation.indices where restored.conversation[index].status == .preparing {
            restored.conversation[index].status = .failed
            restored.conversation[index].text = "上次回答未完成，请重新提问。"
            restored.revision += 1
        }
        for index in restored.assistance.indices where restored.assistance[index].status == .preparing {
            restored.assistance[index].status = .failed
            restored.assistance[index].text = "上次答案准备未完成，可重新准备。"
            restored.revision += 1
        }
        if let initialMeeting {
            let current = Dictionary(initialMeeting.utterances.map { ($0.id, $0.text) }, uniquingKeysWith: { _, newer in newer })
            latestSpeech = current
            for index in restored.notes.indices {
                if let sources = restored.notes[index].sourceTexts, sources.contains(where: { current[$0.key] != $0.value }) {
                    restored.notes[index].needsReview = true
                    restored.notes[index].isConfirmed = false
                    restored.revision += 1
                }
            }
            for index in restored.assistance.indices where restored.assistance[index].status == .ready && !restored.assistance[index].utteranceIDs.isEmpty {
                let pins = restored.assistance[index].sourceTexts
                if pins == nil || restored.assistance[index].utteranceIDs.contains(where: { current[$0] == nil || current[$0] != pins?[$0] }) {
                    restored.assistance[index].status = .stale; restored.revision += 1
                }
            }
            for index in restored.assistance.indices where restored.assistance[index].kind == .question && restored.assistance[index].status == .resolved {
                guard !Self.meetingHasAnswer(question: restored.assistance[index].question, utteranceIDs: restored.assistance[index].utteranceIDs, in: initialMeeting) else { continue }
                restored.assistance[index].status = .insufficientEvidence
                restored.assistance[index].text = "会议中尚未听到对该问题的明确回答；以下内容仅供待核对：\n\(restored.assistance[index].text)"
                restored.revision += 1
            }
            for index in restored.conversation.indices where restored.conversation[index].status == .ready && !restored.conversation[index].utteranceIDs.isEmpty {
                let pins = restored.conversation[index].sourceTexts
                if pins == nil || restored.conversation[index].utteranceIDs.contains(where: { current[$0] == nil || current[$0] != pins?[$0] }) {
                    restored.conversation[index].status = .stale; restored.revision += 1
                }
            }
        }
        self.state = restored
    }

    public func snapshot() -> AssistantState { state }

    public func updates() -> AsyncStream<AssistantState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<AssistantState>.makeStream(bufferingPolicy: .bufferingNewest(16))
        continuation.yield(state)
        observers[id] = continuation
        continuation.onTermination = { @Sendable [weak self] _ in Task { await self?.removeObserver(id) } }
        return stream
    }

    private func removeObserver(_ id: UUID) { observers[id] = nil }

    private func schedulePublication() {
        guard !publicationScheduled else { return }
        publicationScheduled = true
        Task { [weak self] in await self?.publishState() }
    }

    private func publishState() {
        publicationScheduled = false
        for observer in observers.values { observer.yield(state) }
    }

    public func dismissAssistance(_ id: UUID) {
        guard let index = state.assistance.firstIndex(where: { $0.id == id }) else { return }
        state.assistance[index].isDismissed = true
        state.revision += 1
    }

    public func markAsked(_ id: UUID) {
        guard let index = state.assistance.firstIndex(where: { $0.id == id && $0.kind == .followUp }) else { return }
        state.assistance[index].isAsked = true
        state.revision += 1
    }

    public func retryAssistance(_ id: UUID, in meeting: MeetingRecord) async {
        guard state.preferences.questionsEnabled, !state.suggestionsPaused,
              let index = state.assistance.firstIndex(where: { $0.id == id && $0.kind == .question && !$0.isDismissed && $0.status != .preparing }) else { return }
        let current = Dictionary(meeting.utterances.map { ($0.id, $0.text) }, uniquingKeysWith: { _, newer in newer })
        if current != latestSpeech { generation = UUID(); sourceRevision += 1; latestSpeech = current }
        state.assistance[index].status = .preparing
        state.assistance[index].text = "正在结合当前会议与所选资料重新准备答案…"
        state.revision += 1
        await prepareUnansweredQuestions(in: meeting, request: generation, only: id)
    }

    public func setSuggestionsPaused(_ paused: Bool) {
        state.suggestionsPaused = paused
        if paused {
            for index in state.assistance.indices where state.assistance[index].status == .preparing {
                state.assistance[index].status = .stale
            }
        }
        state.revision += 1
    }

    public func setPreferences(_ preferences: AssistantPreferences) {
        guard preferences != state.preferences else { return }
        state.preferences = preferences
        state.processedSpeech = nil
        if !preferences.questionsEnabled {
            for index in state.assistance.indices where state.assistance[index].status == .preparing {
                state.assistance[index].status = .stale
            }
        }
        state.revision += 1
    }

    public func setKnowledgeScope(_ scope: KnowledgeScope) {
        guard scope != state.knowledgeScope else { return }
        state.knowledgeScope = scope
        state.processedSpeech = nil
        generation = UUID()
        cancelQuestion()
        for index in state.conversation.indices where state.conversation[index].status == .ready || state.conversation[index].status == .insufficientEvidence {
            state.conversation[index].status = .stale
        }
        for index in state.assistance.indices where state.assistance[index].status == .ready || state.assistance[index].status == .preparing || state.assistance[index].status == .insufficientEvidence {
            state.assistance[index].status = .stale
        }
        state.revision += 1
    }

    public func cancelQuestion(requestID: UUID? = nil) {
        guard requestID == nil || requestID == questionGeneration else { return }
        state.revision += 1
        questionGeneration = UUID()
        for index in state.conversation.indices where state.conversation[index].status == .preparing {
            state.conversation[index].status = .cancelled
        }
    }

    public func refreshKnowledgeSources() async {
        if let knowledgeLibrary {
            let version = await knowledgeLibrary.currentEvidenceVersion
            guard version != checkedKnowledgeVersion else { return }
            checkedKnowledgeVersion = version
        }
        for answer in state.conversation where answer.status == .ready || answer.status == .insufficientEvidence {
            guard !(await knowledgeIsCurrent(answer.knowledge)) else { continue }
            if let index = state.conversation.firstIndex(where: { $0.id == answer.id && $0.status == answer.status && $0.knowledge == answer.knowledge }) {
                state.conversation[index].status = .stale
                state.revision += 1
            }
        }
        for card in state.assistance where card.status == .ready || card.status == .insufficientEvidence || card.status == .resolved {
            guard !(await knowledgeIsCurrent(card.knowledge)) else { continue }
            if let index = state.assistance.firstIndex(where: { $0.id == card.id && $0.status == card.status && $0.knowledge == card.knowledge }) {
                state.assistance[index].status = .stale
                state.revision += 1
            }
        }
    }

    public func ask(_ text: String, in meeting: MeetingRecord, selectedUtteranceID: UUID? = nil, requestID: UUID? = nil) async {
        guard !Task.isCancelled, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        cancelQuestion()
        if let requestID { questionGeneration = requestID }
        let request = questionGeneration
        let sourcesAtRequest = sourceRevision
        let id = UUID()
        state.conversation.append(AssistantExchange(id: id, question: text, text: "", status: .preparing, utteranceIDs: []))
        state.revision += 1
        do {
            let selection = meeting.speechEvidence(for: selectedUtteranceID)
            let selectedText = selection.utterance?.text ?? ""
            let knowledge = try await knowledgeLibrary?.search(text + " " + selectedText, scope: state.knowledgeScope) ?? []
            guard questionGeneration == request, !Task.isCancelled else { return }
            let question = AssistantQuestion(text: text, selectedUtteranceID: selectedUtteranceID,
                selectedUtterance: selection.utterance, selectionRequiresReview: selection.status == .superseded || selection.status == .revised)
            let output = try await model.generate(AssistantContext(meeting: meeting, notes: state.notes, assistance: state.assistance, suggestionsPaused: state.suggestionsPaused, question: question, knowledge: knowledge))
            let currentKnowledge = await knowledgeIsCurrent(knowledge)
            guard questionGeneration == request, !Task.isCancelled,
                  let index = state.conversation.firstIndex(where: { $0.id == id }) else { return }
            var evidence = meeting.utterances
            if let selected = selection.utterance, !evidence.contains(where: { $0.id == selected.id }) { evidence.append(selected) }
            let available = Set(evidence.map(\.id))
            if let answer = output.answer {
                state.conversation[index].contextNote = output.contextNote
                let referencesValid = Set(answer.utteranceIDs).isSubset(of: available)
                    && Set(answer.passageIDs).isSubset(of: Set(knowledge.map(\.id)))
                let hasEvidence = !answer.utteranceIDs.isEmpty || !answer.passageIDs.isEmpty
                let topicMatches = Self.answerAddressesQuestion(answer.text, question: text)
                let knowledgeCitationRequired = !knowledge.isEmpty && Self.requiresKnowledgeCitation(for: text)
                let missingKnowledgeCitation = answer.status == .ready && knowledgeCitationRequired && answer.passageIDs.isEmpty
                let missingKnowledgeConditions = knowledgeCitationRequired
                    ? Self.missingKnowledgeConditions(in: answer.text, sources: knowledge.map(\.text)) : []
                let unverifiedInsufficientConclusion = answer.status == .insufficientEvidence && knowledgeCitationRequired
                    && (Self.hasUnverifiedKnowledgeConclusion(answer.text, question: text)
                        || Self.containsDefinitiveNegativeDecision(answer.text))
                let sourceTexts = evidence.map(\.text) + knowledge.map(\.text)
                let unsupportedConflictSelection = Self.selectsUnprioritizedConflict(answer.text, question: text, sources: sourceTexts)
                let conflictSources = Self.requiresMultipleKnowledgeSources(for: text, knowledge: knowledge)
                let citedDocumentIDs = Set(knowledge.filter { answer.passageIDs.contains($0.id) }.map(\.documentID))
                let missingConflictCitation = conflictSources && citedDocumentIDs.count < Set(knowledge.map(\.documentID)).count
                let conflictExplanationTerms = ["一致", "相同", "不一致", "冲突", "不同", "矛盾", "两份"]
                let missingConflictExplanation = conflictSources && !conflictExplanationTerms.contains { answer.text.localizedCaseInsensitiveContains($0) }
                let conflictEvidenceGap = missingConflictCitation || missingConflictExplanation
                let unresolvedKnowledgeConditions = answer.status == .ready && knowledgeCitationRequired
                    && Self.leavesKnowledgeConditionsUnresolved(answer.text)
                let missingTimelineFacts = Self.missingTimelineFacts(for: text, answer: answer.text, evidence: evidence)
                let alteredDates = Self.alteredDateSources(in: answer.text, evidence: evidence)
                let valid = referencesValid && hasEvidence && (answer.status != .ready || topicMatches) && !unsupportedConflictSelection
                    && !missingKnowledgeCitation && !conflictEvidenceGap && missingKnowledgeConditions.isEmpty && !unresolvedKnowledgeConditions && missingTimelineFacts.isEmpty && alteredDates.isEmpty
                let explainsMissingEvidence = referencesValid && answer.status == .insufficientEvidence
                    && !answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                var safeText: String
                if !alteredDates.isEmpty {
                    safeText = Self.alteredDateExplanation(alteredDates)
                } else if !topicMatches {
                    safeText = Self.missingTopicExplanation(for: text)
                } else if unverifiedInsufficientConclusion {
                    safeText = "现有记录不足以确定结论，请核对所引用资料中的条件及现场进展。"
                } else if missingKnowledgeCitation {
                    safeText = "答案没有携带所选资料的引用，暂不能核对；请重试或补充明确的资料依据。"
                } else if conflictEvidenceGap {
                    safeText = Self.comparisonNeedsReview(knowledge)
                } else if unsupportedConflictSelection {
                    safeText = conflictSources ? Self.comparisonNeedsReview(knowledge) : Self.unprioritizedConflictExplanation
                } else if !missingKnowledgeConditions.isEmpty {
                    safeText = Self.missingKnowledgeConditionExplanation(missingKnowledgeConditions, sources: knowledge.map(\.text))
                } else {
                    let timeline = missingTimelineFacts.prefix(2).joined(separator: "\n")
                    safeText = timeline.isEmpty ? answer.text : answer.text + "\n相关会议原话（请核对）：\n" + timeline
                }
                if !missingTimelineFacts.isEmpty {
                    let timeline = missingTimelineFacts.prefix(2).joined(separator: "\n")
                    if !timeline.isEmpty && !safeText.contains(timeline) {
                        safeText += "\n相关会议原话（请核对）：\n" + timeline
                    }
                }
                state.conversation[index].text = !topicMatches || unverifiedInsufficientConclusion || missingKnowledgeCitation || !missingKnowledgeConditions.isEmpty || unsupportedConflictSelection
                    || conflictEvidenceGap || unresolvedKnowledgeConditions || !missingTimelineFacts.isEmpty || !alteredDates.isEmpty || valid || explainsMissingEvidence
                    ? safeText : "缺少可核对的来源，请补充资料或确认现场信息。"
                state.conversation[index].status = valid && answer.status == .ready ? .ready : .insufficientEvidence
                // A response can be insufficient evidence and still carry old
                // passages. Once the cited knowledge changed during generation,
                // that result must be reviewed regardless of its answer status.
                if !currentKnowledge { state.conversation[index].status = .stale }
                if valid && question.selectionRequiresReview { state.conversation[index].status = .stale }
                let requestSources = Dictionary(evidence.map { ($0.id, $0.text) }, uniquingKeysWith: { _, newer in newer })
                if valid && sourceRevision != sourcesAtRequest && answer.utteranceIDs.contains(where: { latestSpeech[$0] != requestSources[$0] }) {
                    state.conversation[index].status = .stale
                }
                let citedIDs = Set(answer.utteranceIDs.filter { available.contains($0) } + alteredDates.map(\.id))
                state.conversation[index].utteranceIDs = evidence.filter { citedIDs.contains($0.id) }.map(\.id)
                state.conversation[index].knowledge = conflictSources && (conflictEvidenceGap || unsupportedConflictSelection) ? knowledge : knowledge.filter { answer.passageIDs.contains($0.id) }
                state.conversation[index].sourceTexts = Dictionary(evidence.filter { citedIDs.contains($0.id) }.map { ($0.id, $0.text) }, uniquingKeysWith: { _, newer in newer })
            } else {
                state.conversation[index].text = "辅助服务未返回可用答案，可以重试。"
                state.conversation[index].status = .failed
            }
            state.revision += 1
        } catch {
            guard questionGeneration == request, let index = state.conversation.firstIndex(where: { $0.id == id }) else { return }
            state.conversation[index].status = Task.isCancelled ? .cancelled : .failed
            state.conversation[index].text = Task.isCancelled ? "已取消" : error.localizedDescription
            state.revision += 1
        }
    }

    public func editNote(_ id: UUID, text: String) throws {
        guard let index = state.notes.firstIndex(where: { $0.id == id }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WorkspaceError.invalidTransition }
        state.notes[index].revisions.append(state.notes[index].text)
        state.notes[index].text = text
        state.notes[index].isUserEdited = true
        state.notes[index].isConfirmed = false
        state.revision += 1
    }

    public func confirmNote(_ id: UUID) throws {
        guard let index = state.notes.firstIndex(where: { $0.id == id }) else { throw WorkspaceError.invalidTransition }
        state.notes[index].isConfirmed = true
        state.notes[index].needsReview = false
        if !latestSpeech.isEmpty { state.notes[index].sourceTexts = latestSpeech.filter { state.notes[index].utteranceIDs.contains($0.key) } }
        state.revision += 1
    }

    public func updateTask(_ id: UUID, ownerUtteranceID: UUID?, due: String?, confirmed: Bool, completed: Bool) throws {
        guard let index = state.notes.firstIndex(where: { $0.id == id && $0.kind == .action }) else { throw WorkspaceError.invalidTransition }
        let previous = state.notes[index]
        if previous.ownerUtteranceID != ownerUtteranceID || previous.due != due || previous.isConfirmed != confirmed || previous.isCompleted != completed {
            state.notes[index].revisionHistory.append(NoteRevision(id: UUID(), changedAt: Date(), kind: previous.kind, text: previous.text,
                utteranceIDs: previous.utteranceIDs, ownerUtteranceID: previous.ownerUtteranceID, due: previous.due,
                isConfirmed: previous.isConfirmed, isCompleted: previous.isCompleted, sourceTexts: previous.sourceTexts))
        }
        state.notes[index].ownerUtteranceID = ownerUtteranceID
        state.notes[index].due = due
        state.notes[index].isConfirmed = confirmed
        state.notes[index].isCompleted = completed
        state.notes[index].isUserEdited = true
        if confirmed { try confirmNote(id) }
        state.revision += 1
    }

    public func acceptNoteUpdate(_ id: UUID) throws {
        guard let index = state.notes.firstIndex(where: { $0.id == id }),
              let update = state.notes[index].proposedUpdate else { throw WorkspaceError.invalidTransition }
        let previous = state.notes[index]
        state.notes[index].revisionHistory.append(NoteRevision(id: UUID(), changedAt: Date(), kind: previous.kind, text: previous.text,
            utteranceIDs: previous.utteranceIDs, ownerUtteranceID: previous.ownerUtteranceID, due: previous.due,
            isConfirmed: previous.isConfirmed, isCompleted: previous.isCompleted, sourceTexts: previous.sourceTexts))
        state.notes[index].revisions.append(state.notes[index].text)
        state.notes[index].text = update.text
        state.notes[index].kind = update.kind
        state.notes[index].utteranceIDs = update.utteranceIDs
        state.notes[index].ownerUtteranceID = update.ownerUtteranceID
        state.notes[index].due = update.due
        state.notes[index].proposedUpdate = nil
        state.notes[index].isConfirmed = false
        state.notes[index].sourceTexts = latestSpeech.isEmpty ? nil : latestSpeech.filter { update.utteranceIDs.contains($0.key) }
        state.notes[index].needsReview = false
        state.revision += 1
    }

    public func dismissNoteUpdate(_ id: UUID) throws {
        guard let index = state.notes.firstIndex(where: { $0.id == id }),
              state.notes[index].proposedUpdate != nil else { throw WorkspaceError.invalidTransition }
        state.notes[index].proposedUpdate = nil
        state.revision += 1
    }

    public func observe(_ meeting: MeetingRecord, forceRefresh: Bool = false) async {
        sourceRevision += 1
        latestSpeech = Dictionary(meeting.utterances.map { ($0.id, $0.text) }, uniquingKeysWith: { _, newer in newer })
        for index in state.assistance.indices where state.assistance[index].kind == .question && state.assistance[index].status == .resolved {
            guard !Self.meetingHasAnswer(question: state.assistance[index].question, utteranceIDs: state.assistance[index].utteranceIDs, in: meeting) else { continue }
            state.assistance[index].status = .insufficientEvidence
            state.assistance[index].text = "会议中尚未听到对该问题的明确回答；以下内容仅供待核对：\n\(state.assistance[index].text)"
            state.revision += 1
        }
        for index in state.notes.indices {
            if let sources = state.notes[index].sourceTexts,
               sources.contains(where: { latestSpeech[$0.key] != $0.value }) {
                state.notes[index].needsReview = true
                state.notes[index].isConfirmed = false
                state.revision += 1
            }
        }
        for index in state.assistance.indices where state.assistance[index].status == .ready || state.assistance[index].status == .preparing {
            if sourceChanged(state.assistance[index].sourceTexts, ids: state.assistance[index].utteranceIDs) {
                state.assistance[index].status = .stale; state.revision += 1
            }
        }
        for index in state.conversation.indices where state.conversation[index].status == .ready {
            if sourceChanged(state.conversation[index].sourceTexts, ids: state.conversation[index].utteranceIDs) {
                state.conversation[index].status = .stale; state.revision += 1
            }
        }
        guard meeting.utterances.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return }
        guard state.preferences.minutesEnabled || (!state.suggestionsPaused && (state.preferences.questionsEnabled || state.preferences.remindersEnabled)) else { return }
        let pending = Set(meeting.utterances.filter { forceRefresh || state.processedSpeech?[$0.id] != $0.text }.map(\.id))
        guard !pending.isEmpty else { return }
        if state.preferences.questionsEnabled, !state.suggestionsPaused {
            for speech in meeting.utterances.suffix(12) {
                let text = speech.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isExplicitQuestion(text) else { continue }
                guard !state.assistance.contains(where: {
                    $0.kind == .question && (Self.questionKey($0.question) == Self.questionKey(text)
                        || ($0.utteranceIDs.contains(speech.id) && $0.sourceTexts?[speech.id] == speech.text))
                }) else { continue }
                state.assistance.append(AssistanceCard(id: UUID(), kind: .question, question: text,
                    text: "正在结合会议与所选资料准备答案…", status: .preparing, utteranceIDs: [speech.id], sourceTexts: [speech.id: speech.text]))
                state.revision += 1
            }
        }
        let request = UUID()
        generation = request
        do {
            let query = meeting.utterances.suffix(12).map(\.text).joined(separator: " ")
            let knowledge = try await knowledgeLibrary?.search(query, scope: state.knowledgeScope) ?? []
            guard generation == request, !Task.isCancelled else { return }
            var context = AssistantContext(meeting: meeting, notes: state.notes, assistance: state.assistance, suggestionsPaused: state.suggestionsPaused, knowledge: knowledge, preferences: state.preferences)
            context.utteranceIDsToProcess = pending
            let output = try await model.generate(context)
            let currentKnowledge = await knowledgeIsCurrent(knowledge)
            guard generation == request, !Task.isCancelled else { return }
            guard currentKnowledge else {
                for index in state.assistance.indices where state.assistance[index].status == .preparing {
                    state.assistance[index].status = .stale
                    state.assistance[index].text = "参考资料已变化，可重新准备答案。"
                }
                state.issue = "参考资料在整理期间已更新或移除，本次结果未采用；可重新整理。"
                state.revision += 1
                return
            }
            let available = Set(meeting.utterances.map(\.id))
            let enrichedNotes = output.notes.map { Self.enrichCommitment($0, using: meeting.utterances) }
            let supported = (state.preferences.minutesEnabled ? enrichedNotes : []).filter { proposal in
                !proposal.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !proposal.utteranceIDs.isEmpty && Set(proposal.utteranceIDs).isSubset(of: available)
                && (proposal.ownerUtteranceID == nil || available.contains(proposal.ownerUtteranceID!))
                && Self.yearsAreGrounded(in: proposal.text, sources: meeting.utterances.filter { proposal.utteranceIDs.contains($0.id) }.map(\.text))
                && (!(proposal.kind == .action || proposal.kind == .decision)
                    || meeting.utterances.contains { proposal.utteranceIDs.contains($0.id) && !Self.isQuestionOnly($0.text) })
            }
            let previousIDs = Set(state.notes.map(\.id))
            for candidate in supported {
                var proposal = candidate
                if let due = proposal.due,
                   !meeting.utterances.contains(where: { proposal.utteranceIDs.contains($0.id) && $0.text.contains(due) && !due.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    proposal.due = nil
                }
                let related = state.notes.indices.filter {
                    previousIDs.contains(state.notes[$0].id) && state.notes[$0].kind == proposal.kind && Set(state.notes[$0].utteranceIDs) == Set(proposal.utteranceIDs)
                }
                let index = proposal.id.flatMap { id in state.notes.firstIndex { $0.id == id } }
                    ?? related.first(where: { state.notes[$0].text == proposal.text })
                    ?? (related.count == 1 ? related.first : nil)
                if let index {
                    if state.notes[index].text == proposal.text && state.notes[index].ownerUtteranceID == proposal.ownerUtteranceID && state.notes[index].due == proposal.due { continue }
                    if state.notes[index].isUserEdited || state.notes[index].isConfirmed || state.notes[index].needsReview {
                        state.notes[index].proposedUpdate = proposal
                    } else {
                        state.notes[index].revisions.append(state.notes[index].text)
                        state.notes[index].text = proposal.text
                        state.notes[index].kind = proposal.kind
                        state.notes[index].utteranceIDs = proposal.utteranceIDs
                        state.notes[index].ownerUtteranceID = proposal.ownerUtteranceID
                        state.notes[index].due = proposal.due
                    }
                } else {
                    state.notes.append(AssistantNote(id: UUID(), kind: proposal.kind, text: proposal.text, utteranceIDs: proposal.utteranceIDs, ownerUtteranceID: proposal.ownerUtteranceID, due: proposal.due, sourceTexts: latestSpeech.filter { proposal.utteranceIDs.contains($0.key) }))
                }
            }
            for proposal in output.assistance {
                guard !state.suggestionsPaused else { break }
                guard proposal.kind == .question ? state.preferences.questionsEnabled : state.preferences.remindersEnabled else { continue }
                if state.preferences.distraction == .less, proposal.kind != .question, proposal.priority != .important { continue }
                guard !proposal.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let dismissedInSameContext = !proposal.utteranceIDs.isEmpty && state.assistance.contains { card in
                    card.isDismissed && card.kind == proposal.kind
                        && Set(card.utteranceIDs) == Set(proposal.utteranceIDs)
                        && Set(card.knowledge.map(\.id)) == Set(proposal.passageIDs)
                        && card.sourceTexts != nil && !sourceChanged(card.sourceTexts, ids: card.utteranceIDs)
                }
                guard !dismissedInSameContext else { continue }
                let valid = !proposal.utteranceIDs.isEmpty && Set(proposal.utteranceIDs).isSubset(of: available)
                    && Set(proposal.passageIDs).isSubset(of: Set(knowledge.map(\.id)))
                let questionContext = ([proposal.question] + meeting.utterances.filter { proposal.utteranceIDs.contains($0.id) }.map(\.text)).joined(separator: " ")
                let knowledgeCitationRequired = !knowledge.isEmpty && Self.requiresKnowledgeCitation(for: questionContext)
                let topicMatches = proposal.kind != .question || Self.answerAddressesQuestion(proposal.text, question: proposal.question)
                let missingKnowledgeConditions = proposal.kind == .question && knowledgeCitationRequired
                    ? Self.missingKnowledgeConditions(in: proposal.text, sources: knowledge.map(\.text)) : []
                let missingKnowledgeCitation = proposal.kind == .question && proposal.status == .ready
                    && knowledgeCitationRequired && proposal.passageIDs.isEmpty
                let unsupportedKnowledgeConclusion = proposal.kind == .question && proposal.status == .ready
                    && knowledgeCitationRequired && Self.hasUnverifiedKnowledgeConclusion(proposal.text, question: proposal.question)
                let missingTimelineFacts = proposal.kind == .question
                    ? Self.missingTimelineFacts(for: proposal.question, answer: proposal.text, evidence: meeting.utterances) : []
                let alteredDates = proposal.kind == .question ? Self.alteredDateSources(in: proposal.text, evidence: meeting.utterances) : []
                let unresolvedMeetingQuestion = proposal.kind == .question && proposal.status == .resolved
                    && !Self.meetingHasAnswer(question: proposal.question, utteranceIDs: proposal.utteranceIDs, in: meeting)
                let lacksAnswer = proposal.kind == .question && (proposal.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || Self.questionKey(proposal.text) == Self.questionKey(proposal.question))
                let cardText: String
                if !alteredDates.isEmpty {
                    cardText = Self.alteredDateExplanation(alteredDates)
                } else if !topicMatches {
                    cardText = Self.missingTopicExplanation(for: proposal.question)
                } else if missingKnowledgeCitation {
                    cardText = "答案没有携带所选资料的引用，暂不能核对；请重试或补充明确的资料依据。"
                } else if unsupportedKnowledgeConclusion {
                    let appendix = missingKnowledgeConditions.isEmpty ? "" : "\n" + Self.missingKnowledgeConditionExplanation(missingKnowledgeConditions, sources: knowledge.map(\.text))
                    cardText = "当前资料与现场原话不足以直接下结论；以下内容仅作待核对的候选解读：\n\(proposal.text)" + appendix
                } else if !missingKnowledgeConditions.isEmpty {
                    cardText = Self.missingKnowledgeConditionExplanation(missingKnowledgeConditions, sources: knowledge.map(\.text))
                } else if unresolvedMeetingQuestion {
                    cardText = "会议中尚未听到对该问题的明确回答；以下内容仅供待核对：\n" + proposal.text
                } else if !missingTimelineFacts.isEmpty {
                    cardText = proposal.text + "\n相关会议原话（请核对）：\n" + missingTimelineFacts.prefix(2).joined(separator: "\n")
                } else {
                    cardText = valid ? proposal.text : "缺少可核对的来源，请补充资料或确认现场信息。"
                }
                let citedIDs = Set(proposal.utteranceIDs.filter { available.contains($0) } + alteredDates.map(\.id))
                let card = AssistanceCard(
                    id: UUID(), kind: proposal.kind, question: proposal.question,
                    text: cardText,
                    status: valid && topicMatches && missingKnowledgeConditions.isEmpty && !missingKnowledgeCitation && !unsupportedKnowledgeConclusion && !unresolvedMeetingQuestion && missingTimelineFacts.isEmpty && alteredDates.isEmpty ? (lacksAnswer ? .preparing : proposal.status) : .insufficientEvidence,
                    utteranceIDs: meeting.utterances.filter { citedIDs.contains($0.id) }.map(\.id),
                    priority: proposal.priority,
                    knowledge: knowledge.filter { proposal.passageIDs.contains($0.id) },
                    sourceTexts: latestSpeech.filter { citedIDs.contains($0.key) }, contextNote: output.contextNote
                )
                if let index = state.assistance.firstIndex(where: {
                    $0.id == proposal.id || ($0.kind == proposal.kind && Self.questionKey($0.question) == Self.questionKey(proposal.question))
                    || ($0.kind == .question && proposal.kind == .question && $0.status == .preparing && !Set($0.utteranceIDs).isDisjoint(with: proposal.utteranceIDs))
                }) {
                    if !state.assistance[index].isDismissed {
                        if state.assistance[index].status == .preparing { state.assistance[index].question = proposal.question }
                        state.assistance[index].text = card.text
                        state.assistance[index].status = card.status
                        state.assistance[index].utteranceIDs = card.utteranceIDs
                        state.assistance[index].knowledge = card.knowledge
                        state.assistance[index].sourceTexts = card.sourceTexts
                        state.assistance[index].contextNote = card.contextNote
                        state.assistance[index].priority = card.priority
                    }
                } else { state.assistance.append(card) }
            }
            await prepareUnansweredQuestions(in: meeting, request: request)
            guard generation == request, !Task.isCancelled else { return }
            state.updatedAt = Date()
            state.contextNote = output.contextNote
            let completed = output.processedUtteranceIDs ?? (output.issue == nil ? pending : [])
            var processed = (state.processedSpeech ?? [:]).filter { available.contains($0.key) }
            for speech in meeting.utterances where pending.contains(speech.id) && completed.contains(speech.id) { processed[speech.id] = speech.text }
            state.processedSpeech = processed
            state.issue = !state.preferences.minutesEnabled || supported.count == enrichedNotes.count ? nil : "部分纪要缺少可核对的事实依据，或把提问当作已确定事项，未采用。"
            if let issue = output.issue { state.issue = [state.issue, issue].compactMap { $0 }.joined(separator: "\n") }
            state.revision += 1
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            for index in state.assistance.indices where state.assistance[index].status == .preparing {
                state.assistance[index].status = .failed
                state.assistance[index].text = error.localizedDescription
            }
            state.issue = error.localizedDescription
            state.revision += 1
        }
    }

    private static func questionKey(_ text: String) -> String {
        text.lowercased().components(separatedBy: .punctuationCharacters.union(.whitespacesAndNewlines)).joined()
    }

    /// A model may call a question `resolved` even when the meeting only
    /// contains the question itself. Treat that status as trustworthy only if
    /// the cited meeting evidence also contains a later, non-question utterance.
    /// Keeping this conservative prevents a candidate answer from being shown
    /// as a fact that the participants have already settled.
    private static func meetingHasAnswer(question: String, utteranceIDs: [UUID], in meeting: MeetingRecord) -> Bool {
        let cited = Set(utteranceIDs)
        let questionIndex = meeting.utterances.lastIndex { utterance in
            cited.contains(utterance.id) && (isExplicitQuestion(utterance.text) || questionKey(utterance.text) == questionKey(question))
        }
        guard let questionIndex else { return false }
        return meeting.utterances[(questionIndex + 1)...].contains { utterance in
            cited.contains(utterance.id) && !isQuestionOnly(utterance.text)
        }
    }

    /// A constrained JSON response can still be semantically off-topic. Keep
    /// obviously unrelated "ready" answers from being presented as facts for
    /// amount/cost questions; an evidence gap is safer and actionable.
    private static func answerAddressesQuestion(_ answer: String, question: String) -> Bool {
        let question = question.lowercased()
        let answer = answer.lowercased()
        let amountTerms = ["金额", "费用", "收费", "报价", "成本", "价格", "多少钱", "amount", "fee", "cost", "price"]
        guard amountTerms.contains(where: question.contains) else { return true }
        let amountContextTerms = amountTerms + ["计费", "计价", "单价", "收费标准", "费用标准", "billing", "pricing"]
        return amountContextTerms.contains(where: answer.contains)
    }

    private static func missingTopicExplanation(for question: String) -> String {
        let topic = question.localizedCaseInsensitiveContains("金额") || question.localizedCaseInsensitiveContains("amount") ? "金额" : "费用或金额"
        return "现有会议与资料未提供\(topic)依据，暂不能确定；请补充报价或计费条款。"
    }

    private static func requiresKnowledgeCitation(for question: String) -> Bool {
        let terms = ["条款", "资料", "依据", "根据", "合同", "文档", "文件", "policy", "document", "source"]
        let normalized = question.lowercased()
        return terms.contains(where: normalized.contains)
    }

    private static func requiresMultipleKnowledgeSources(for question: String, knowledge: [KnowledgePassage]) -> Bool {
        guard Set(knowledge.map(\.documentID)).count > 1 else { return false }
        let normalized = question.lowercased()
        let comparisonTerms = ["两份", "两条", "两版", "哪份", "哪一份", "哪个版本", "是否一致", "是否相同", "不一致", "冲突", "conflict", "which version"]
        return comparisonTerms.contains(where: normalized.contains)
    }

    private static let unprioritizedConflictExplanation =
        "两份资料的要求不一致，现有内容没有说明适用优先级或生效范围，不能确定应按哪份执行；请确认版本或签署依据。"

    private static func comparisonNeedsReview(_ knowledge: [KnowledgePassage]) -> String {
        var seen = Set<UUID>()
        let excerpts = knowledge.filter { seen.insert($0.documentID).inserted }.map { passage in
            let excerpt = String(passage.text.prefix(240))
            return "《\(passage.title)》：\(excerpt)\(passage.text.count > 240 ? "…" : "")"
        }
        return "资料是否不一致尚需核对；当前不能确定应按哪份执行，请结合原文确认适用版本：\n" + excerpts.joined(separator: "\n")
    }

    private static func containsDefinitiveNegativeDecision(_ answer: String) -> Bool {
        let phrases = ["不能验收", "无法验收", "不可以验收", "不能上线", "无法上线", "不可以上线", "不能发布", "无法发布", "不可以发布"]
        return phrases.contains(where: answer.contains)
    }

    private static func selectsUnprioritizedConflict(_ answer: String, question: String, sources: [String]) -> Bool {
        let question = question.lowercased()
        let conflictTerms = ["冲突", "不一致", "哪份", "哪个版本", "which version", "conflict"]
        guard conflictTerms.contains(where: question.contains) else { return false }
        let answer = answer.lowercased()
            .replacingOccurrences(of: "应按哪份", with: "哪份")
            .replacingOccurrences(of: "应按哪个版本", with: "哪个版本")
        let selectionTerms = ["应按", "按…执行", "按补充", "优先执行", "should follow", "use the supplemental", "execute"]
        guard selectionTerms.contains(where: answer.contains) else { return false }
        let explicitNoPriority = ["未注明优先级", "未说明优先级", "未标明优先级", "没有优先级", "没有明确优先级", "未注明签署日期或优先级", "未注明签署日期及优先级"]
        if sources.contains(where: { source in explicitNoPriority.contains(where: source.localizedCaseInsensitiveContains) }) { return true }
        let priorityTerms = ["优先级", "以…为准", "以...为准", "取代", "替代", "最新版本", "签署日期", "生效", "effective", "supersedes", "priority"]
        return !priorityTerms.contains(where: { term in sources.contains { $0.localizedCaseInsensitiveContains(term) } })
    }

    private static func hasUnverifiedKnowledgeConclusion(_ answer: String, question: String) -> Bool {
        let normalizedQuestion = question.lowercased()
        guard requiresKnowledgeCitation(for: normalizedQuestion) else { return false }
        let normalizedAnswer = answer.lowercased()
        let definitive = ["不能", "不可以", "不可", "可以", "能否", "应按", "必须", "一定", "无法验收", "无法发布", "无法上线", "cannot", "should follow"]
        guard definitive.contains(where: normalizedAnswer.contains) else { return false }
        let qualifying = ["取决于", "前提", "条件是", "待确认", "尚未确认", "需要确认", "需确认", "无法确定", "不能确定", "尚不清楚", "尚不明确", "依据不足", "请核实", "请确认", "subject to", "depends on"]
        return !qualifying.contains(where: normalizedAnswer.contains)
    }

    /// Cited material often contains multiple prerequisites. A model may cite
    /// the right passage while silently dropping one of those prerequisites;
    /// keep the answer conservative and name the omitted conditions.
    private static func knowledgeConditionTerms(in sources: [String]) -> [String] {
        let conditionMarkers = ["必须", "需要", "需", "要求", "条件", "后才", "之前", "之前才", "before", "must", "required"]
        let groups: [(label: String, variants: [String])] = [
            ("测试", ["测试"]),
            ("确认", ["客户确认", "书面确认", "确认"]),
            ("审批", ["审批"]),
            ("签署", ["签署"]),
            ("付款", ["付款"]),
            ("验收", ["验收"]),
            ("上线", ["上线"]),
            ("交付", ["交付"])
        ]
        return groups.compactMap { group in
            sources.contains { source in
                source.lowercased().components(separatedBy: CharacterSet(charactersIn: "。！？；;\n"))
                    .contains { clause in
                        group.variants.contains(where: clause.contains)
                            && conditionMarkers.contains(where: clause.contains)
                    }
            }
            ? group.label : nil
        }
    }

    private static func missingKnowledgeConditions(in answer: String, sources: [String]) -> [String] {
        let normalizedAnswer = answer.lowercased()
        return knowledgeConditionTerms(in: sources).filter { term in
            switch term {
            case "确认": return !["客户确认", "书面确认", "确认"].contains(where: normalizedAnswer.contains)
            default: return !normalizedAnswer.contains(term)
            }
        }
    }

    private static func missingKnowledgeConditionExplanation(_ missing: [String], sources: [String]) -> String {
        let all = knowledgeConditionTerms(in: sources)
        let conditions = all.isEmpty ? missing : all
        return "引用资料中的前提（\(conditions.joined(separator: "、"))）尚未完整体现，缺少：\(missing.joined(separator: "、"))；当前不能确定，请核对这些条件后再作答。"
    }

    private static func leavesKnowledgeConditionsUnresolved(_ answer: String) -> Bool {
        let normalized = answer.lowercased()
        let terms = ["取决于", "尚未确认", "需要确认", "需确认", "无法确认", "无法确定", "不能确定", "待确认", "前提尚未", "条件未"]
        return terms.contains(where: normalized.contains)
    }

    private static func missingTimelineFacts(for question: String, answer: String, evidence: [Utterance]) -> [String] {
        guard extractDateMarkers(from: question).isEmpty == false else { return [] }
        let candidates = evidence.filter { !$0.text.contains("？") && !$0.text.contains("?") }
        let missing = candidates.filter { utterance in
            let markers = extractDateMarkers(from: utterance.text)
            return !markers.isEmpty && markers.allSatisfy { !answer.contains($0) }
        }
        return missing.map(\.text)
    }

    private static func alteredDateSources(in answer: String, evidence: [Utterance]) -> [Utterance] {
        let statements = evidence.filter { !isQuestionOnly($0.text) }
        let modifiers = ["之前", "以前", "之前的", "前", "之后", "以后", "后"]
        return statements.filter { speech in
            extractDateMarkers(from: speech.text).contains { date in
                modifiers.contains { modifier in
                    let qualified = date + modifier
                    return answer.contains(qualified) && !statements.contains { $0.text.contains(qualified) }
                }
            }
        }
    }

    private static func alteredDateExplanation(_ sources: [Utterance]) -> String {
        "回答中的时间表述与会议原话可能不一致，请核对：\n" + sources.prefix(2).map(\.text).joined(separator: "\n")
    }

    /// Models occasionally preserve a clear commitment in its source text but
    /// omit the structured owner/deadline fields. Recover only those fields
    /// from the same cited utterance; never infer a person or date from an
    /// unrelated sentence.
    private static func enrichCommitment(_ proposal: NoteProposal, using utterances: [Utterance]) -> NoteProposal {
        guard proposal.kind == .action else { return proposal }
        var enriched = proposal
        let cited = utterances.filter { proposal.utteranceIDs.contains($0.id) }
        let commitments = cited.filter { text in
            ["我负责", "我来", "我会", "由我", "I will ", "I'll "].contains { text.text.localizedCaseInsensitiveContains($0) }
        }
        if enriched.ownerUtteranceID == nil { enriched.ownerUtteranceID = commitments.first?.id }
        if !commitments.isEmpty, let due = enriched.due,
           !commitments.contains(where: { $0.text.contains(due) && !isQuestionOnly($0.text) }),
           (due.contains("?") || due.contains("？") || cited.contains { $0.text.contains(due) && isQuestionOnly($0.text) }) {
            enriched.due = nil
        }
        if enriched.due == nil {
            for speech in commitments {
                if let quote = extractDeadlineQuote(from: speech.text) {
                    enriched.due = quote
                    break
                }
            }
        }
        return enriched
    }

    private static func extractDeadlineQuote(from text: String) -> String? {
        let patterns = [
            #"(?:[0-9一二三四五六七八九十〇零两]{2,4}年)?[0-9一二三四五六七八九十〇零两]{1,2}月[0-9一二三四五六七八九十〇零两]{1,3}[日号]"#,
            #"(?:本|下|上)?(?:周|星期)[一二三四五六日天](?:上午|中午|下午|晚上)?(?:之前|以前|前|截止)?"#,
            #"(?:本|下|上)周末(?:之前|以前|前|截止)?"#,
            #"(?:今天|明天|后天|月底|月末|本月底|下月底)(?:之前|以前|前|截止)?"#,
            #"[0-9]{4}[-/][0-9]{1,2}[-/][0-9]{1,2}"#
        ]
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if let match = expression.firstMatch(in: text, range: range), let result = Range(match.range, in: text) {
                return String(text[result])
            }
        }
        return nil
    }

    private static func extractDateMarkers(from text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: "[0-9一二三四五六七八九十〇零两]+月[0-9一二三四五六七八九十〇零两]+日") else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    private static func yearsAreGrounded(in text: String, sources: [String]) -> Bool {
        func years(_ text: String) -> Set<String> {
            let digits: [Character: Character] = ["〇": "0", "零": "0", "一": "1", "二": "2", "三": "3", "四": "4", "五": "5", "六": "6", "七": "7", "八": "8", "九": "9"]
            let normalized = String(text.map { digits[$0] ?? $0 })
            guard let expression = try? NSRegularExpression(pattern: "(?<![0-9])[12][0-9]{3}(?=\\s*年|[-/][0-9]{1,2}[-/][0-9]{1,2})") else { return [] }
            return Set(expression.matches(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)).compactMap {
                Range($0.range, in: normalized).map { String(normalized[$0]) }
            })
        }
        return years(text).isSubset(of: sources.reduce(into: Set<String>()) { $0.formUnion(years($1)) })
    }

    private static func isExplicitQuestion(_ text: String) -> Bool {
        guard text.count >= 2 else { return false }
        if text.contains("？") || text.contains("?") { return true }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "。.,，!！…\"“”'")))
        if words.hasSuffix("吗") { return true }
        return words.range(of: "^(can|could|should|would|will|do|does|did|is|are|was|were|has|have)\\s+(we|you|i|it|they|he|she|this|that|there|the)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func isQuestionOnly(_ text: String) -> Bool {
        let sentences = text.split { "。.!！\n".contains($0) }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return !sentences.isEmpty && sentences.allSatisfy { $0.contains("？") || $0.contains("?") || Self.isExplicitQuestion($0) }
    }

    private func prepareUnansweredQuestions(in meeting: MeetingRecord, request: UUID, only id: UUID? = nil) async {
        let pending = state.assistance.filter { $0.kind == .question && $0.status == .preparing && !$0.isDismissed && (id == nil || $0.id == id) }
        let available = Set(meeting.utterances.map(\.id))
        for card in pending {
            guard generation == request, !Task.isCancelled, !state.suggestionsPaused, state.preferences.questionsEnabled else { return }
            do {
                let knowledge = try await knowledgeLibrary?.search(card.question, scope: state.knowledgeScope) ?? []
                guard generation == request, !Task.isCancelled else { return }
                let selected = card.utteranceIDs.first.flatMap { id in meeting.utterances.first { $0.id == id } }
                let question = AssistantQuestion(text: card.question, selectedUtteranceID: selected?.id, selectedUtterance: selected)
                let output = try await model.generate(AssistantContext(meeting: meeting, notes: state.notes, assistance: state.assistance,
                    suggestionsPaused: state.suggestionsPaused, question: question, knowledge: knowledge, preferences: state.preferences))
                let currentKnowledge = await knowledgeIsCurrent(knowledge)
                guard generation == request, !Task.isCancelled, !state.suggestionsPaused, state.preferences.questionsEnabled,
                      let index = state.assistance.firstIndex(where: { $0.id == card.id && !$0.isDismissed && $0.status == .preparing }) else { continue }
                guard let answer = output.answer else {
                    state.assistance[index].status = .failed
                    state.assistance[index].text = "辅助服务未返回可用答案，可重试准备。"
                    state.revision += 1
                    continue
                }
                let referencesValid = Set(answer.utteranceIDs).isSubset(of: available)
                    && Set(answer.passageIDs).isSubset(of: Set(knowledge.map(\.id)))
                let topicMatches = Self.answerAddressesQuestion(answer.text, question: card.question)
                let knowledgeCitationRequired = !knowledge.isEmpty && Self.requiresKnowledgeCitation(for: card.question)
                let missingKnowledgeConditions = knowledgeCitationRequired
                    ? Self.missingKnowledgeConditions(in: answer.text, sources: knowledge.map(\.text)) : []
                let missingKnowledgeCitation = answer.status == .ready && knowledgeCitationRequired && answer.passageIDs.isEmpty
                let unsupportedKnowledgeConclusion = answer.status == .ready && knowledgeCitationRequired
                    && Self.hasUnverifiedKnowledgeConclusion(answer.text, question: card.question)
                let unresolvedKnowledgeConditions = answer.status == .ready && knowledgeCitationRequired
                    && Self.leavesKnowledgeConditionsUnresolved(answer.text)
                let unsupportedConflictSelection = Self.selectsUnprioritizedConflict(
                    answer.text,
                    question: card.question,
                    sources: meeting.utterances.map(\.text) + knowledge.map(\.text)
                )
                let missingTimelineFacts = Self.missingTimelineFacts(for: card.question, answer: answer.text, evidence: meeting.utterances)
                let alteredDates = Self.alteredDateSources(in: answer.text, evidence: meeting.utterances)
                let supported = referencesValid && topicMatches && missingKnowledgeConditions.isEmpty
                    && !missingKnowledgeCitation && !unsupportedKnowledgeConclusion
                    && !unresolvedKnowledgeConditions && !unsupportedConflictSelection && missingTimelineFacts.isEmpty && alteredDates.isEmpty
                    && (!answer.utteranceIDs.isEmpty || !answer.passageIDs.isEmpty)
                let explainsMissing = referencesValid && answer.status == .insufficientEvidence
                state.assistance[index].text = !alteredDates.isEmpty
                    ? Self.alteredDateExplanation(alteredDates)
                    : !topicMatches
                    ? Self.missingTopicExplanation(for: card.question)
                    : unsupportedConflictSelection
                    ? Self.unprioritizedConflictExplanation
                    : missingKnowledgeCitation
                    ? "答案没有携带所选资料的引用，暂不能核对；请重试或补充明确的资料依据。"
                    : unsupportedKnowledgeConclusion
                    ? "当前资料与现场原话不足以直接下结论；以下内容仅作待核对的候选解读：\n\(answer.text)"
                    : !missingKnowledgeConditions.isEmpty
                    ? Self.missingKnowledgeConditionExplanation(missingKnowledgeConditions, sources: knowledge.map(\.text))
                    : !missingTimelineFacts.isEmpty
                    ? answer.text + "\n相关会议原话（请核对）：\n" + missingTimelineFacts.prefix(2).joined(separator: "\n")
                    : (supported || explainsMissing ? answer.text : "缺少可核对的来源，请补充资料或确认现场信息。")
                state.assistance[index].status = supported && answer.status == .ready ? .ready : .insufficientEvidence
                if !currentKnowledge { state.assistance[index].status = .stale }
                var seen = Set<UUID>()
                state.assistance[index].utteranceIDs = (card.utteranceIDs + answer.utteranceIDs.filter { available.contains($0) } + alteredDates.map(\.id)).filter { seen.insert($0).inserted }
                state.assistance[index].sourceTexts = latestSpeech.filter { state.assistance[index].utteranceIDs.contains($0.key) }
                state.assistance[index].knowledge = knowledge.filter { answer.passageIDs.contains($0.id) }
                state.assistance[index].contextNote = output.contextNote
                state.revision += 1
            } catch {
                guard generation == request, !Task.isCancelled,
                      let index = state.assistance.firstIndex(where: { $0.id == card.id && !$0.isDismissed && $0.status == .preparing }) else { continue }
                state.assistance[index].status = .failed
                state.assistance[index].text = error.localizedDescription
                state.revision += 1
            }
        }
    }

    private func knowledgeIsCurrent(_ passages: [KnowledgePassage]) async -> Bool {
        guard let knowledgeLibrary, !passages.isEmpty else { return true }
        return await knowledgeLibrary.areCurrent(passages.map(\.id))
    }

    private func sourceChanged(_ pins: [UUID: String]?, ids: [UUID]) -> Bool {
        guard !ids.isEmpty else { return false }
        guard let pins else { return true }
        return ids.contains { latestSpeech[$0] == nil || latestSpeech[$0] != pins[$0] }
    }
}
