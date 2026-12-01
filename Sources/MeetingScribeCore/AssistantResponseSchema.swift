import Foundation

/// Ollama's constrained decoder receives the same evidence boundary as the domain validator.
indirect enum AssistantResponseSchema: Encodable {
    case object([String: AssistantResponseSchema])
    case array(AssistantResponseSchema, maximum: Int? = nil)
    case string([String]? = nil, maximumLength: Int? = nil)
    case nullable(AssistantResponseSchema)
    case null

    private enum CodingKeys: String, CodingKey {
        case type, properties, required, additionalProperties, items, maxItems, anyOf
        case values = "enum"
        case maximumLength = "maxLength"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .object(let properties):
            try container.encode("object", forKey: .type)
            try container.encode(properties, forKey: .properties)
            try container.encode(properties.keys.sorted(), forKey: .required)
            try container.encode(false, forKey: .additionalProperties)
        case .array(let items, let maximum):
            try container.encode("array", forKey: .type)
            try container.encode(items, forKey: .items)
            try container.encodeIfPresent(maximum, forKey: .maxItems)
        case .string(let values, let maximumLength):
            try container.encode("string", forKey: .type)
            try container.encodeIfPresent(values, forKey: .values)
            try container.encodeIfPresent(maximumLength, forKey: .maximumLength)
        case .nullable(let schema):
            try container.encode([schema, .null], forKey: .anyOf)
        case .null:
            try container.encode("null", forKey: .type)
        }
    }

    static func output(for context: AssistantContext) -> Self {
        var speechIDs = Set(context.meeting.utterances.map { $0.id.uuidString })
        if let selectedID = context.question?.selectedUtteranceID,
           context.meeting.utterances.contains(where: { $0.id == selectedID }) { speechIDs.insert(selectedID.uuidString) }
        if let selected = context.question?.selectedUtterance { speechIDs.insert(selected.id.uuidString) }
        let passageIDs = Set(context.knowledge.map { $0.id.uuidString })
        func referenceArray(_ ids: Set<String>) -> Self {
            ids.isEmpty ? .array(.string(), maximum: 0) : .array(.string(ids.sorted()))
        }
        func optionalID(_ ids: [UUID]) -> Self {
            ids.isEmpty ? .null : .nullable(.string(ids.map(\.uuidString).sorted()))
        }
        let note: Self = .object([
            "id": optionalID(context.notes.map(\.id)), "kind": .string(["topic", "decision", "action", "openQuestion"]),
            "text": .string(maximumLength: 600), "utteranceIDs": referenceArray(speechIDs),
            "ownerUtteranceID": optionalID(context.meeting.utterances.map(\.id)),
            "due": .nullable(.object(["quote": .string(maximumLength: 120), "utteranceID": .string(speechIDs.isEmpty ? nil : speechIDs.sorted())]))
        ])
        let assistance: Self = .object([
            "id": optionalID(context.assistance.map(\.id)), "kind": .string(["question", "reminder", "followUp"]),
            "question": .string(maximumLength: 180), "text": .string(maximumLength: 900), "status": .string(["ready", "insufficientEvidence", "resolved", "stale"]),
            "priority": .string(["normal", "important"]), "utteranceIDs": referenceArray(speechIDs), "passageIDs": referenceArray(passageIDs)
        ])
        let answer: Self = .object([
            "text": .string(maximumLength: 1_200), "status": .string(["ready", "insufficientEvidence"]),
            "utteranceIDs": referenceArray(speechIDs), "passageIDs": referenceArray(passageIDs)
        ])
        let manual = context.question != nil
        return .object([
            "notes": .array(note, maximum: manual || !context.preferences.minutesEnabled ? 0 : nil),
            "assistance": .array(assistance, maximum: manual || context.suggestionsPaused || (!context.preferences.questionsEnabled && !context.preferences.remindersEnabled) ? 0 : nil),
            "answer": manual ? answer : .null
        ])
    }
}
