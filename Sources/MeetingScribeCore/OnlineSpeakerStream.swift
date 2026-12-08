import Foundation

/// A single provider stream. Speaker numbers are provisional stream-local labels,
/// not verified people and not reusable across independent connections.
public struct OnlineSpeakerStream: Sendable {
    public struct Sentence: Equatable, Sendable {
        public let id: Int
        public let text: String
        public let speakerID: Int?
        public let start: TimeInterval
        public let end: TimeInterval
        public let isFinal: Bool
    }

    public enum StreamError: Error, Equatable, Sendable {
        case invalidResponse
        case service(Int)
        case wrongStream
    }

    private var sentenceByID: [Int: Sentence] = [:]
    public var sentences: [Sentence] { sentenceByID.values.sorted { $0.id < $1.id } }
    public private(set) var changedSentences: [Sentence] = []
    public private(set) var isFinished = false
    private var streamID: String?
    public init(expectedVoiceID: String? = nil) { self.streamID = expectedVoiceID }

    public mutating func receive(_ data: Data) throws {
        let message: Message
        do { message = try JSONDecoder().decode(Message.self, from: data) }
        catch { throw StreamError.invalidResponse }
        guard message.code == 0 else { throw StreamError.service(message.code) }
        guard !message.voiceID.isEmpty else { throw StreamError.invalidResponse }
        if let streamID, streamID != message.voiceID { throw StreamError.wrongStream }
        guard !isFinished, message.final == nil || message.final == 0 || message.final == 1 else { throw StreamError.invalidResponse }
        guard let parts = message.sentences?.items else {
            streamID = message.voiceID
            isFinished = message.final == 1
            changedSentences = []
            return
        }
        guard parts.allSatisfy({ $0.id >= 0 && (0...1).contains($0.kind) && (-1...9).contains($0.speaker)
            && $0.start >= 0 && $0.end >= $0.start }) else { throw StreamError.invalidResponse }
        streamID = message.voiceID
        isFinished = message.final == 1
        var changed = Set<Int>()
        for part in parts {
            let sentence = Sentence(id: part.id, text: part.text, speakerID: part.speaker == -1 ? nil : part.speaker,
                start: Double(part.start) / 1_000, end: Double(part.end) / 1_000, isFinal: part.kind == 1)
            if let old = sentenceByID[sentence.id], (old == sentence || (old.isFinal && !sentence.isFinal)) { continue }
            sentenceByID[sentence.id] = sentence
            changed.insert(sentence.id)
        }
        changedSentences = changed.sorted().compactMap { sentenceByID[$0] }
    }

    private struct Message: Decodable {
        let code: Int
        let voiceID: String
        let sentences: Parts?
        let final: Int?
        enum CodingKeys: String, CodingKey { case code, voiceID = "voice_id", sentences, final }
    }
    private struct Parts: Decodable {
        let items: [Part]
        private enum CodingKeys: String, CodingKey { case sentenceList = "sentence_list" }
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.sentenceList) { items = try container.decode([Part].self, forKey: .sentenceList) }
            else { items = [try Part(from: decoder)] }
        }
    }
    private struct Part: Decodable {
        let text: String
        let kind: Int
        let id: Int
        let speaker: Int
        let start: Int
        let end: Int
        enum CodingKeys: String, CodingKey {
            case text = "sentence", kind = "sentence_type", id = "sentence_id", speaker = "speaker_id"
            case start = "start_time", end = "end_time"
        }
    }
}
