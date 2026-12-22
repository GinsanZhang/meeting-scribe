import Foundation

public enum MeetingMode: String, Codable, Sendable {
    case online, inPerson
}

public enum AudioSource: String, Codable, Sendable {
    case microphone, system
}

public enum MeetingPhase: String, Codable, Sendable {
    case preparing, loading, recording, finishing, review, archived, cancelled, failed
}

public enum WorkspaceError: Error, Equatable, LocalizedError {
    case invalidTransition
    case notRecording
    case invalidUtterance

    public var errorDescription: String? {
        switch self {
        case .invalidTransition: "当前会议状态不支持此操作"
        case .notRecording: "会议已经停止，无法接收新的发言"
        case .invalidUtterance: "发言内容或时间范围无效"
        }
    }
}

public struct SpeakerIdentity: Codable, Equatable, Sendable {
    public let id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    public static let you = SpeakerIdentity(id: "you", name: "我")
    public static let remote = SpeakerIdentity(id: "remote", name: "对方")
    public static let unknown = SpeakerIdentity(id: "unknown", name: "未知")
}

public struct Utterance: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public let start: TimeInterval
    public let end: TimeInterval
    public let source: AudioSource
    public var speaker: SpeakerIdentity
    public var originalSpeaker: SpeakerIdentity?

    public init(
        id: UUID = UUID(), text: String, start: TimeInterval, end: TimeInterval,
        source: AudioSource, speaker: SpeakerIdentity
    ) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
        self.source = source
        self.speaker = speaker
    }
}

/// Selection captured when the session is created; later preference changes do not
/// rewrite it. Source failures remain separately recorded in `sourceIssues`.
public struct MeetingRecordingSettings: Codable, Equatable, Sendable {
    public let transcriptionModel: String
    public let transcriptionProvider: String
    public let systemAudioEnabled: Bool
    public let speakerModelID: String?
    public let expectedSpeakers: Int?
    /// The assistant selection is captured at meeting start so later settings
    /// changes cannot make an archived answer appear to have used another model.
    public let assistantProvider: String?
    public let assistantModel: String?
    public init(transcriptionModel: String, systemAudioEnabled: Bool, speakerModelID: String? = nil, expectedSpeakers: Int? = nil,
                assistantProvider: String? = nil, assistantModel: String? = nil, transcriptionProvider: String = "online") {
        self.transcriptionModel = transcriptionModel
        self.transcriptionProvider = transcriptionProvider
        self.systemAudioEnabled = systemAudioEnabled
        self.speakerModelID = speakerModelID
        self.expectedSpeakers = expectedSpeakers
        self.assistantProvider = assistantProvider
        self.assistantModel = assistantModel
    }

    private enum CodingKeys: String, CodingKey {
        case transcriptionModel, transcriptionProvider, systemAudioEnabled, speakerModelID, expectedSpeakers, assistantProvider, assistantModel
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        transcriptionModel = try values.decode(String.self, forKey: .transcriptionModel)
        transcriptionProvider = try values.decodeIfPresent(String.self, forKey: .transcriptionProvider) ?? "online"
        systemAudioEnabled = try values.decode(Bool.self, forKey: .systemAudioEnabled)
        speakerModelID = try values.decodeIfPresent(String.self, forKey: .speakerModelID)
        expectedSpeakers = try values.decodeIfPresent(Int.self, forKey: .expectedSpeakers)
        assistantProvider = try values.decodeIfPresent(String.self, forKey: .assistantProvider)
        assistantModel = try values.decodeIfPresent(String.self, forKey: .assistantModel)
    }
}

public struct MeetingRecord: Identifiable, Codable, Sendable {
    public let id: UUID
    public var title: String
    public let mode: MeetingMode
    public var startedAt: Date?
    public var endedAt: Date?
    public var phase: MeetingPhase = .preparing
    public var failureMessage: String?
    public var projectID: UUID?
    public var audioRemovedAt: Date?
    public var sourceIssues: [CaptureSourceIssue]?
    public var processingIssues: [MeetingProcessingIssue]?
    public var utteranceHistory: [Utterance]?
    public var utterances: [Utterance] = []
    public var recordingSettings: MeetingRecordingSettings?
    /// User-written context supplied before recording starts. The assistant sees
    /// it as background (never as instructions) while minutes are generated.
    public var background: String?
    /// What the meeting is expected to achieve; used to follow progress and
    /// surface gaps without treating goals as confirmed outcomes.
    public var goals: String?
    public internal(set) var revision: Int? = 0

    public init(id: UUID = UUID(), title: String, mode: MeetingMode, recordingSettings: MeetingRecordingSettings? = nil,
                background: String? = nil, goals: String? = nil) {
        self.id = id
        self.title = title
        self.mode = mode
        self.recordingSettings = recordingSettings
        self.background = background
        self.goals = goals
    }

    public func speechEvidence(for id: UUID?, textAtGeneration: String? = nil) -> MeetingSpeechEvidence {
        let current = utterances.first { $0.id == id }
        let previous = utteranceHistory?.last { $0.id == id && (textAtGeneration == nil || $0.text == textAtGeneration) }
        if let current {
            if let textAtGeneration, current.text != textAtGeneration {
                return MeetingSpeechEvidence(utterance: previous ?? current, status: .revised)
            }
            return MeetingSpeechEvidence(utterance: current, status: .current)
        }
        return MeetingSpeechEvidence(utterance: previous, status: previous == nil ? .missing : .superseded)
    }

    mutating func advanceRevision() { revision = (revision ?? 0) + 1 }
}

public enum MeetingSpeechEvidenceStatus: Sendable { case current, revised, superseded, missing }
public struct MeetingSpeechEvidence: Sendable {
    public let utterance: Utterance?
    public let status: MeetingSpeechEvidenceStatus
}

/// The observable meeting timeline. Audio sources retain independent timestamps.
public struct MeetingWorkspace: Sendable {
    public private(set) var record: MeetingRecord

    public init(title: String, mode: MeetingMode, recordingSettings: MeetingRecordingSettings? = nil,
                background: String? = nil, goals: String? = nil) {
        record = MeetingRecord(title: title, mode: mode, recordingSettings: recordingSettings,
                               background: background, goals: goals)
    }

    public mutating func start(at date: Date) throws {
        guard record.phase == .preparing || record.phase == .loading else { throw WorkspaceError.invalidTransition }
        record.startedAt = date
        record.phase = .recording
        record.advanceRevision()
    }

    public mutating func beginPreparation() throws {
        guard record.phase == .preparing else { throw WorkspaceError.invalidTransition }
        record.phase = .loading
        record.advanceRevision()
    }

    public mutating func requestStop(at date: Date) throws {
        guard record.phase == .recording else { throw WorkspaceError.invalidTransition }
        record.endedAt = date
        record.phase = .finishing
        record.advanceRevision()
    }

    public mutating func complete() throws {
        guard record.phase == .finishing else { throw WorkspaceError.invalidTransition }
        record.phase = .review
        record.advanceRevision()
    }

    public mutating func cancel(at date: Date) throws {
        guard record.phase == .preparing || record.phase == .loading || record.phase == .recording else { throw WorkspaceError.invalidTransition }
        record.endedAt = date
        record.phase = .cancelled
        record.advanceRevision()
    }

    public mutating func fail(_ message: String, at date: Date) {
        record.phase = .failed
        record.failureMessage = message
        record.endedAt = date
        record.advanceRevision()
    }

    public mutating func append(_ utterance: Utterance) throws {
        guard record.phase == .recording || record.phase == .finishing else { throw WorkspaceError.notRecording }
        guard utterance.start.isFinite, utterance.end.isFinite, utterance.start >= 0,
              utterance.end > utterance.start, !utterance.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError.invalidUtterance
        }
        if let index = record.utterances.firstIndex(where: { $0.id == utterance.id }) {
            if record.utterances[index] != utterance { record.utteranceHistory = (record.utteranceHistory ?? []) + [record.utterances[index]] }
            record.utterances[index] = utterance
        } else {
            record.utterances.append(utterance)
        }
        record.utterances.sort { $0.start < $1.start }
        record.advanceRevision()
    }

    public mutating func retireSpeech(_ ids: Set<UUID>) throws {
        guard [.recording, .finishing].contains(record.phase) else { throw WorkspaceError.notRecording }
        let retired = record.utterances.filter { ids.contains($0.id) }
        if !retired.isEmpty {
            record.utteranceHistory = (record.utteranceHistory ?? []) + retired
            record.utterances.removeAll { ids.contains($0.id) }
            record.advanceRevision()
        }
    }

    public mutating func sourceChanged(_ event: CaptureSourceEvent) {
        guard [.recording, .finishing].contains(record.phase) else { return }
        var issues = record.sourceIssues ?? []
        switch event {
        case .interrupted(let source, let time, let message):
            guard time.isFinite, time >= 0, !issues.contains(where: { $0.source == source && $0.end == nil }) else { return }
            issues.append(CaptureSourceIssue(id: UUID(), source: source, start: time, end: nil, message: message))
        case .resumed(let source, let time):
            guard let index = issues.lastIndex(where: { $0.source == source && $0.end == nil }), time.isFinite, time >= issues[index].start else { return }
            issues[index].end = time
        }
        record.sourceIssues = issues
        record.advanceRevision()
    }

    public mutating func captureGap(source: AudioSource, start: TimeInterval, end: TimeInterval) {
        guard [.recording, .finishing].contains(record.phase), start.isFinite, end.isFinite,
              start >= 0, end > start else { return }
        var issues = record.sourceIssues ?? []
        guard !issues.contains(where: { $0.source == source && $0.start <= start && ($0.end ?? .infinity) >= end }) else { return }
        issues.append(CaptureSourceIssue(id: UUID(), source: source, start: start, end: end,
            message: "此时段未收到音频数据，可能是静音或音源中断，建议核对。"))
        record.sourceIssues = issues
        record.advanceRevision()
    }

    public mutating func processingFailed(_ issue: MeetingProcessingIssue) {
        record.processingIssues = (record.processingIssues ?? []) + [issue]
        record.advanceRevision()
    }

    public mutating func recordingInterrupted(_ message: String) {
        guard [.recording, .finishing].contains(record.phase) else { return }
        record.failureMessage = "录制或音频保存提前中止：\(message)。请审阅已保存内容，并核对中断后的缺失部分。"
        record.advanceRevision()
    }
}
