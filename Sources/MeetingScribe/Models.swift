import Foundation

/// 线上会议：麦克风 + 系统音双通道；线下会议：单个麦克风收全屋声音。
enum MeetingMode: String, CaseIterable, Identifiable {
    case online
    case inPerson

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .online: return "线上会议"
        case .inPerson: return "线下会议"
        }
    }
}

enum AudioSource: String, Sendable {
    case microphone
    case system
}

/// Who is speaking. Online meetings get channel-level labels
/// (mic = you, system audio = everyone else); in-person labels come from the
/// selected online service when enabled or from manual association.
struct SpeakerLabel: Hashable, Sendable {
    let id: String
    let displayName: String

    static let you = SpeakerLabel(id: "you", displayName: "我")
    static let other = SpeakerLabel(id: "other", displayName: "对方")
    static let unknown = SpeakerLabel(id: "unknown", displayName: "未知")

    static func numbered(_ index: Int) -> SpeakerLabel {
        SpeakerLabel(id: "speaker-\(index)", displayName: "说话人 \(index + 1)")
    }
}

struct TranscriptSegment: Identifiable, Sendable {
    let id: UUID
    let text: String
    /// Seconds since the recording started.
    let start: TimeInterval
    let end: TimeInterval
    let speaker: SpeakerLabel
    let source: AudioSource

    init(id: UUID = UUID(), text: String, start: TimeInterval, end: TimeInterval, speaker: SpeakerLabel, source: AudioSource) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
        self.speaker = speaker
        self.source = source
    }
}

enum TranscriptionProvider: String, CaseIterable, Identifiable, Sendable {
    case online
    case tencent
    case qwenASR

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .online: return "在线 · 硅基流动"
        case .tencent: return "在线 · 腾讯云（说话人分离）"
        case .qwenASR: return "在线 · 阿里云百炼 Qwen-Audio（流式）"
        }
    }

    static func active(for stored: String?) -> TranscriptionProvider {
        switch stored {
        case Self.tencent.rawValue: return .tencent
        case Self.qwenASR.rawValue: return .qwenASR
        default: return .online
        }
    }
}

enum SummaryProvider: String, CaseIterable, Identifiable, Sendable {
    case openRouter
    case siliconFlow

    var id: String { rawValue }

    static func active(for stored: String?) -> SummaryProvider {
        stored == Self.openRouter.rawValue ? .openRouter : .siliconFlow
    }

    func selectedModel(_ stored: String?) -> String {
        let value = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? defaultModel : value
    }

    var displayName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .siliconFlow: return "硅基流动"
        }
    }

    var defaultModel: String {
        switch self {
        case .openRouter: return "qwen/qwen2.5-7b-instruct"
        case .siliconFlow: return "Qwen/Qwen2.5-7B-Instruct"
        }
    }

    /// OpenAI-compatible chat completions endpoint.
    var chatCompletionsURL: URL? {
        switch self {
        case .openRouter: return URL(string: "https://openrouter.ai/api/v1/chat/completions")
        case .siliconFlow: return URL(string: "https://api.siliconflow.cn/v1/chat/completions")
        }
    }

    /// Qwen3-series models on SiliconFlow enable thinking by default, which can
    /// push a live-summary request past its response deadline.
    func disablesThinking(for model: String) -> Bool {
        guard self == .siliconFlow else { return false }
        let name = model.lowercased()
        return name.contains("qwen3") || name.contains("qwq")
    }

    var needsAPIKey: Bool { true }
}

/// UserDefaults keys for settings. API keys live in the app's credential file,
/// never in UserDefaults and never in the repo.
enum SettingsKey {
    static let summaryProvider = "summaryProvider"
    static let openRouterModel = "openRouterModel"
    static let siliconFlowModel = "siliconFlowModel"
    static let transcriptionProvider = "transcriptionProvider"
    static let onlineTranscriptionModel = "onlineTranscriptionModel"
    static let tencentAppID = "tencentSpeakerAppID"
    static let tencentSecretID = "tencentSpeakerSecretID"
    static let tencentSecretKey = "tencentSpeakerSecretKey"
    static let qwenAPIKey = "qwenAPIKey"
    static let qwenWorkspaceID = "qwenWorkspaceID"
    static let expectedSpeakers = "expectedSpeakers"
    static let glossary = "transcriptionGlossary"
    static let speechSeparationEnabled = "speechSeparationEnabled"
    static let meetingMode = "meetingMode"
    static let captureSystemAudio = "captureSystemAudio"
    static let microphoneUID = "microphoneUID"
}
