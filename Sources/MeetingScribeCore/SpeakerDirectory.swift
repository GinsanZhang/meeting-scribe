import Foundation

public struct SpeakerContact: Identifiable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var identity: SpeakerIdentity { SpeakerIdentity(id: "contact:\(id.uuidString)", name: name) }
}

public enum SpeakerLinkScope: Codable, Equatable, Sendable {
    case utterance, meetingSpeaker, selectedUtterances(Set<UUID>)
}
public struct SpeakerAssociationResult: Sendable {
    public let record: MeetingRecord
    public let undoID: UUID
    public let affectedCount: Int
}

public struct VoiceObservation: Sendable {
    public let embedding: [Float]
    public let modelID: String
    public let duration: TimeInterval
    public let rms: Float
    public let hasOverlap: Bool
    public let clippedFraction: Float
    public init(embedding: [Float], modelID: String, duration: TimeInterval, rms: Float, hasOverlap: Bool, clippedFraction: Float = 0) {
        self.embedding = embedding; self.modelID = modelID; self.duration = duration; self.rms = rms; self.hasOverlap = hasOverlap
        self.clippedFraction = clippedFraction
    }
}

public struct RememberedVoice: Identifiable, Codable, Sendable {
    public let id: UUID
    public let contactID: UUID
    public let modelID: String
    fileprivate let embedding: [Float]
}

public struct VoiceCandidate: Sendable {
    public let contact: SpeakerContact
    public let similarity: Float
    public let requiresConfirmation = true
}

public enum VoiceReferenceError: LocalizedError {
    case insufficientQuality
    public var errorDescription: String? { "这段声音不足以记住声纹。请选取至少 3 秒、声音清晰且没有多人重叠的片段。" }
}

/// Identity bindings never rewrite the original audio or model's speaker groups.
public actor SpeakerDirectory {
    private struct Link: Codable {
        let id: UUID
        let meetingID: UUID
        let utteranceID: UUID
        let originalGroup: String
        let contactID: UUID
        let scope: SpeakerLinkScope
    }
    private struct Storage: Codable {
        var contacts: [SpeakerContact] = []
        var links: [Link] = []
        var voices: [RememberedVoice]?
    }
    private let file: URL
    private var storage: Storage
    private var committedStorage: Storage

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("speakers.json")
        storage = FileManager.default.fileExists(atPath: file.path)
            ? try JSONDecoder().decode(Storage.self, from: Data(contentsOf: file)) : Storage()
        committedStorage = storage
    }

    public func contacts(query: String = "") -> [SpeakerContact] {
        storage.contacts.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    public func createContact(name: String) throws -> SpeakerContact {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceError.invalidUtterance }
        let contact = SpeakerContact(id: UUID(), name: name)
        storage.contacts.append(contact)
        try persist()
        return contact
    }

    public func rememberedVoices() -> [RememberedVoice] { storage.voices ?? [] }

    public func rememberVoice(for contactID: UUID, observation: VoiceObservation) throws -> RememberedVoice {
        guard storage.contacts.contains(where: { $0.id == contactID }) else { throw WorkspaceError.invalidTransition }
        guard let embedding = usableEmbedding(observation) else { throw VoiceReferenceError.insufficientQuality }
        let reference = RememberedVoice(id: UUID(), contactID: contactID, modelID: observation.modelID, embedding: embedding)
        storage.voices = (storage.voices ?? []) + [reference]
        try persist()
        return reference
    }

    public func forgetVoice(_ id: UUID) throws {
        storage.voices = (storage.voices ?? []).filter { $0.id != id }
        try persist()
    }

    /// Permanently removes identity bindings for a meeting that has already
    /// been deleted from the archive. Other meetings and remembered voices
    /// remain untouched so a restored meeting can still retain its bindings.
    public func removeAssociations(for meetingID: UUID) throws {
        storage.links.removeAll { $0.meetingID == meetingID }
        try persist()
    }

    public func matchVoice(_ observation: VoiceObservation) -> VoiceCandidate? {
        guard let embedding = usableEmbedding(observation) else { return nil }
        var scores: [UUID: Float] = [:]
        for voice in storage.voices ?? [] where voice.modelID == observation.modelID && voice.embedding.count == embedding.count {
            let similarity = zip(voice.embedding, embedding).reduce(Float(0)) { $0 + $1.0 * $1.1 }
            scores[voice.contactID] = max(scores[voice.contactID] ?? -1, similarity)
        }
        let ordered = scores.sorted { $0.value > $1.value }
        // With only one remembered reference there is no competing score to
        // establish a margin. Use a higher absolute bar so a lookalike voice
        // remains unknown instead of becoming a misleading recommendation.
        let minimumSimilarity: Float = ordered.count == 1 ? 0.97 : 0.90
        guard let first = ordered.first, first.value >= minimumSimilarity,
              ordered.count == 1 || first.value - ordered[1].value >= 0.08,
              let contact = storage.contacts.first(where: { $0.id == first.key }) else { return nil }
        return VoiceCandidate(contact: contact, similarity: first.value)
    }

    private func usableEmbedding(_ observation: VoiceObservation) -> [Float]? {
        guard observation.duration.isFinite, observation.duration >= 3,
              observation.rms.isFinite, observation.rms >= 0.01,
              observation.clippedFraction.isFinite, (0...0.05).contains(observation.clippedFraction),
              !observation.hasOverlap, !observation.modelID.isEmpty else { return nil }
        return MeetingSpeakerTracker.normalized(observation.embedding)
    }

    public func associate(_ record: MeetingRecord, utteranceID: UUID, contactID: UUID, scope: SpeakerLinkScope) throws -> SpeakerAssociationResult {
        guard storage.contacts.contains(where: { $0.id == contactID }),
              let utterance = record.utterances.first(where: { $0.id == utteranceID }) else { throw WorkspaceError.invalidTransition }
        let group = (utterance.originalSpeaker ?? utterance.speaker).id
        let link = Link(id: UUID(), meetingID: record.id, utteranceID: utteranceID, originalGroup: group, contactID: contactID, scope: scope)
        storage.links.append(link)
        try persist()
        let affected = record.utterances.filter { matches(link, utterance: $0) }.count
        return SpeakerAssociationResult(record: resolve(record), undoID: link.id, affectedCount: affected)
    }

    public func resolve(_ record: MeetingRecord) -> MeetingRecord {
        var result = record
        result.utterances = record.utterances.map { original in
            var utterance = original
            let base = original.originalSpeaker ?? original.speaker
            utterance.originalSpeaker = base
            utterance.speaker = base
            for link in storage.links where link.meetingID == record.id {
                if matches(link, utterance: original),
                   let contact = storage.contacts.first(where: { $0.id == link.contactID }) {
                    utterance.speaker = contact.identity
                }
            }
            return utterance
        }
        if let history = record.utteranceHistory {
            var historical = record
            historical.utterances = history
            historical.utteranceHistory = nil
            result.utteranceHistory = resolve(historical).utterances
        }
        return result
    }

    public func undo(_ id: UUID, in record: MeetingRecord) throws -> MeetingRecord {
        guard let index = storage.links.firstIndex(where: { $0.id == id && $0.meetingID == record.id }) else { throw WorkspaceError.invalidTransition }
        storage.links.remove(at: index)
        try persist()
        return resolve(record)
    }

    private func persist() throws {
        do {
            try JSONEncoder().encode(storage).write(to: file, options: .atomic)
            committedStorage = storage
        } catch { storage = committedStorage; throw error }
    }

    private func matches(_ link: Link, utterance: Utterance) -> Bool {
        switch link.scope {
        case .utterance: return link.utteranceID == utterance.id
        case .meetingSpeaker: return link.originalGroup == (utterance.originalSpeaker ?? utterance.speaker).id
        case .selectedUtterances(let ids): return ids.contains(utterance.id)
        }
    }
}
