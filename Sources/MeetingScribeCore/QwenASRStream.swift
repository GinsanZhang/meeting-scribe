import Foundation

public struct QwenASRCredentials: Equatable, Sendable {
    public let apiKey: String
    public let workspaceID: String

    public init(apiKey: String, workspaceID: String) {
        self.apiKey = apiKey
        self.workspaceID = workspaceID
    }
}

public struct QwenASRContextMessage: Equatable, Sendable {
    public let role: String
    public let text: String

    public init(role: String, text: String) {
        self.role = role
        self.text = text
    }
}

public enum QwenASRConfigurationError: LocalizedError, Equatable, Sendable {
    case missingCredentials
    case invalidWorkspaceID

    public var errorDescription: String? {
        switch self {
        case .missingCredentials: "请先配置阿里云百炼 / 千问平台的 API Key。"
        case .invalidWorkspaceID: "接入地址格式不正确：可留空使用千问平台北京地址，或填 WorkspaceId / 形如 https://cn-beijing.maas.qianwenaiapi.com 的地址。"
        }
    }
}

/// Builds the Qwen-Audio-ASR-Streaming WebSocket messages. The service uses a
/// workspace-specific endpoint and a `run-task` / `finish-task` control channel
/// while audio travels as binary frames.
public struct QwenASRRunTask: Equatable, Sendable {
    public static let modelID = "qwen-audio-3.1-asr-flash-streaming"
    public static let defaultVADModel = "far_field_meeting_16k"

    public var taskID: String
    public var model: String
    public var vocabulary: [String: Int]
    public var context: [QwenASRContextMessage]
    public var vadModel: String
    public var maxSentenceSilence: Int?
    public var heartbeat: Bool

    public init(taskID: String = UUID().uuidString.lowercased(), model: String = QwenASRRunTask.modelID,
                vocabulary: [String: Int] = [:], context: [QwenASRContextMessage] = [],
                vadModel: String = QwenASRRunTask.defaultVADModel,
                maxSentenceSilence: Int? = nil, heartbeat: Bool = true) {
        self.taskID = taskID
        self.model = model
        self.vocabulary = vocabulary
        self.context = context
        self.vadModel = vadModel
        self.maxSentenceSilence = maxSentenceSilence
        self.heartbeat = heartbeat
    }

    /// Glossary entries become ordinary hotwords at weight 4. The service
    /// accepts weights 1...5 (or 50 for super hotwords), at most 15 characters
    /// per entry and at most 2000 entries per request.
    public static func vocabulary(from terms: [String]) -> [String: Int] {
        var result: [String: Int] = [:]
        for term in terms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 15, result[trimmed] == nil else { continue }
            result[trimmed] = 4
            if result.count >= 2000 { break }
        }
        return result
    }

    /// Beijing endpoint on the Qwen platform; accepted when no address is set.
    public static let defaultEndpoint = "wss://cn-beijing.maas.qianwenaiapi.com/api-ws/v1/inference"

    /// Accepts three forms:
    /// - empty: the Qwen platform Beijing endpoint;
    /// - a base URL or host such as `https://cn-beijing.maas.qianwenaiapi.com/compatible-mode/v1`,
    ///   rewritten to `wss://<host>/api-ws/v1/inference` on an approved MaaS host;
    /// - a bare Bailian WorkspaceId such as `llm-xxxx`, expanded to its Beijing host.
    public static func endpoint(workspaceID: String) throws -> URL {
        let trimmed = workspaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let url = URL(string: defaultEndpoint) { return url }
        let urlCandidate = trimmed.contains("://") ? trimmed : (trimmed.contains(".") ? "https://\(trimmed)" : nil)
        if let urlCandidate, let components = URLComponents(string: urlCandidate),
           let host = components.host?.lowercased(), isApprovedHost(host),
           let url = URL(string: "wss://\(host)/api-ws/v1/inference") {
            return url
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        if trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }),
           let url = URL(string: "wss://\(trimmed).cn-beijing.maas.aliyuncs.com/api-ws/v1/inference") {
            return url
        }
        throw QwenASRConfigurationError.invalidWorkspaceID
    }

    private static func isApprovedHost(_ host: String) -> Bool {
        let suffixes = ["maas.qianwenaiapi.com", "maas.aliyuncs.com"]
        return suffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public func messageData() throws -> Data {
        var parameters: [String: Any] = [
            "format": "pcm",
            "sample_rate": 16_000,
            "vad_model": vadModel,
            "heartbeat": heartbeat,
        ]
        if !vocabulary.isEmpty { parameters["vocabulary"] = vocabulary }
        if let maxSentenceSilence { parameters["max_sentence_silence"] = maxSentenceSilence }
        var input: [String: Any] = [:]
        if !context.isEmpty {
            input["context"] = context.map { message -> [String: Any] in
                [
                    "role": message.role,
                    "content": [[
                        "type": message.role == "user" ? "input_text" : "text",
                        "text": message.text,
                    ]],
                ]
            }
        }
        let body: [String: Any] = [
            "header": ["action": "run-task", "task_id": taskID, "streaming": "duplex"],
            "payload": [
                "task_group": "audio",
                "task": "asr",
                "function": "recognition",
                "model": model,
                "parameters": parameters,
                "input": input,
            ],
        ]
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    public func finishTaskData() throws -> Data {
        let body: [String: Any] = [
            "header": ["action": "finish-task", "task_id": taskID, "streaming": "duplex"],
            "payload": ["input": [:]],
        ]
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }
}

/// Incremental decoder for Qwen-Audio-ASR-Streaming server events. Sentence
/// timestamps arrive in milliseconds and are converted to seconds; sentence
/// IDs are stable within one connection.
public struct QwenASRStream: Sendable {
    public enum StreamError: Error, Equatable, Sendable {
        case invalidResponse
        case notStarted
        case taskFailed(String)
    }

    private var sentenceByID: [Int: OnlineSpeakerStream.Sentence] = [:]
    public private(set) var changedSentences: [OnlineSpeakerStream.Sentence] = []
    public private(set) var isStarted = false
    public private(set) var isFinished = false

    public var sentences: [OnlineSpeakerStream.Sentence] {
        sentenceByID.values.sorted { $0.id < $1.id }
    }

    public init() {}

    public mutating func receive(_ data: Data) throws {
        let event: Event
        do { event = try JSONDecoder().decode(Event.self, from: data) }
        catch { throw StreamError.invalidResponse }
        guard let name = event.header.event else { throw StreamError.invalidResponse }
        changedSentences = []
        switch name {
        case "task-started":
            isStarted = true
        case "result-generated":
            guard isStarted else { throw StreamError.notStarted }
            guard let part = event.payload?.output?.sentence, part.heartbeat != true else { return }
            let text = (part.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let start = Double(part.beginTime ?? 0) / 1_000
            // Intermediate and heartbeat sentences may omit end_time (null);
            // they carry no usable span, and the integrator only persists
            // sentences with a positive duration.
            guard let id = part.sentenceID, id >= 0, start >= 0,
                  let endTime = part.endTime else { return }
            let end = Double(endTime) / 1_000
            guard end >= start, !text.isEmpty else { return }
            let sentence = OnlineSpeakerStream.Sentence(id: id, text: text, speakerID: part.speakerID,
                start: start, end: end, isFinal: part.sentenceEnd == true)
            if let old = sentenceByID[id], old == sentence || (old.isFinal && !sentence.isFinal) { return }
            sentenceByID[id] = sentence
            changedSentences = [sentence]
        case "task-finished":
            isFinished = true
        case "task-failed":
            let detail = [event.header.errorCode ?? "", event.header.errorMessage ?? ""]
                .filter { !$0.isEmpty }.joined(separator: ": ")
            throw StreamError.taskFailed(detail.isEmpty ? "任务失败" : detail)
        default:
            break
        }
    }

    private struct Event: Decodable {
        let header: Header
        let payload: Payload?
    }

    private struct Header: Decodable {
        let event: String?
        let errorCode: String?
        let errorMessage: String?

        enum CodingKeys: String, CodingKey {
            case event, errorCode = "error_code", errorMessage = "error_message"
        }
    }

    private struct Payload: Decodable {
        let output: Output?
    }

    private struct Output: Decodable {
        let sentence: Part?
    }

    private struct Part: Decodable {
        let sentenceID: Int?
        let text: String?
        let beginTime: Int?
        let endTime: Int?
        let sentenceEnd: Bool?
        let heartbeat: Bool?
        let speakerID: Int?

        enum CodingKeys: String, CodingKey {
            case sentenceID = "sentence_id", text, beginTime = "begin_time", endTime = "end_time"
            case sentenceEnd = "sentence_end", heartbeat, speakerID = "speaker_id"
        }
    }
}

/// One Qwen streaming task. `start()` sends `run-task` and waits for
/// `task-started` before any audio is accepted; `finishSending()` sends
/// `finish-task` and the connection completes on `task-finished`.
public actor QwenASRConnection: OnlineTranscriptConnection {
    public enum ConnectionError: Error, Equatable {
        case invalidState, invalidAudio, endedBeforeAudioFinished
    }

    private enum State {
        case idle, connecting, sending, finishing, finished, closed
    }

    private let socket: any OnlineSpeakerSocket
    private let runTask: Data
    private let finishTask: Data
    private var stream = QwenASRStream()
    private var state: State = .idle

    public init(socket: any OnlineSpeakerSocket, runTask: Data, finishTask: Data) {
        self.socket = socket
        self.runTask = runTask
        self.finishTask = finishTask
    }

    public var isFinished: Bool { state == .finished }
    public var sentences: [OnlineSpeakerStream.Sentence] { stream.sentences }
    public func isStreamFinished() -> Bool { state == .finished }

    public func start() async throws {
        try Task.checkCancellation()
        guard state == .idle else { throw ConnectionError.invalidState }
        state = .connecting
        do {
            try await socket.connect()
            try await socket.send(.text(String(decoding: runTask, as: UTF8.self)))
            while !stream.isStarted {
                guard !stream.isFinished else { throw ConnectionError.endedBeforeAudioFinished }
                let message = try await socket.receive()
                try stream.receive(Data(message.utf8))
            }
            guard state == .connecting else { throw ConnectionError.invalidState }
            state = .sending
        } catch {
            state = .closed
            await socket.close()
            throw error
        }
    }

    public func send(samples: [Float]) async throws {
        guard state == .sending else { throw ConnectionError.invalidState }
        guard samples.allSatisfy(\.isFinite) else { throw ConnectionError.invalidAudio }
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clipped = max(-1, min(1, sample))
            let value = Int16(max(-32768, min(32767, Int((clipped * 32768).rounded()))))
            let bits = UInt16(bitPattern: value)
            data.append(UInt8(truncatingIfNeeded: bits))
            data.append(UInt8(truncatingIfNeeded: bits >> 8))
        }
        do { try await socket.send(.binary(data)) }
        catch { state = .closed; await socket.close(); throw error }
    }

    public func receive() async throws -> [OnlineSpeakerStream.Sentence] {
        try await readMessage()
        return stream.sentences
    }

    public func receiveChanges() async throws -> [OnlineSpeakerStream.Sentence] {
        try await readMessage()
        return stream.changedSentences
    }

    private func readMessage() async throws {
        guard state == .sending || state == .finishing else { throw ConnectionError.invalidState }
        do {
            let message = try await socket.receive()
            guard state == .sending || state == .finishing else { throw ConnectionError.invalidState }
            try stream.receive(Data(message.utf8))
        } catch {
            state = .closed
            await socket.close()
            throw error
        }
        if stream.isFinished {
            guard state == .finishing else {
                state = .closed
                await socket.close()
                throw ConnectionError.endedBeforeAudioFinished
            }
            state = .finished
            await socket.close()
        }
    }

    public func finishSending() async throws {
        guard state == .sending else { throw ConnectionError.invalidState }
        state = .finishing
        do { try await socket.send(.text(String(decoding: finishTask, as: UTF8.self))) }
        catch { state = .closed; await socket.close(); throw error }
    }

    public func close() async {
        state = .closed
        await socket.close()
    }
}

/// Opens one short streaming task with a second of silence to verify that the
/// saved credentials, workspace endpoint, and WebSocket handshake all work.
/// It sends no microphone or meeting audio.
public enum QwenASRConnectionCheck {
    public enum CheckError: LocalizedError, Equatable {
        case timedOut

        public var errorDescription: String? {
            switch self {
            case .timedOut: "百炼连接测试超时，请检查网络、API Key 和业务空间 ID。"
            }
        }
    }

    public static func run(credentials: QwenASRCredentials, timeout: TimeInterval = 20) async throws {
        try await AsyncDeadline.run(timeout: timeout, timeoutError: CheckError.timedOut) {
            let factory = QwenASRConnectionFactory(credentialsProvider: { credentials })
            try await factory.prepare()
            let connection = try await factory.makeConnection(for: .microphone)
            defer { Task { await connection.close() } }
            try await connection.start()
            try await connection.send(samples: [Float](repeating: 0, count: 1_600))
            try await connection.finishSending()
            while !(await connection.isStreamFinished()) {
                _ = try await connection.receiveChanges()
            }
        }
    }
}

/// Creates one authenticated Qwen streaming task per audio source. Hotwords
/// come from the meeting glossary so decoding is biased before recognition,
/// which the SiliconFlow batch endpoint cannot do.
public actor QwenASRConnectionFactory: OnlineSpeakerConnectionFactory {
    private let credentialsProvider: @Sendable () async throws -> QwenASRCredentials?
    private let vocabulary: [String: Int]
    private let context: [QwenASRContextMessage]
    private let vadModel: String
    private var credentials: QwenASRCredentials?

    public init(credentialsProvider: @escaping @Sendable () async throws -> QwenASRCredentials?,
                vocabulary: [String: Int] = [:], context: [QwenASRContextMessage] = [],
                vadModel: String = QwenASRRunTask.defaultVADModel) {
        self.credentialsProvider = credentialsProvider
        self.vocabulary = vocabulary
        self.context = context
        self.vadModel = vadModel
    }

    public func prepare() async throws {
        credentials = nil
        try Task.checkCancellation()
        guard let value = try await credentialsProvider(),
              !value.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw QwenASRConfigurationError.missingCredentials
        }
        try Task.checkCancellation()
        _ = try QwenASRRunTask.endpoint(workspaceID: value.workspaceID)
        credentials = value
    }

    public func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection {
        guard let credentials else { throw QwenASRConfigurationError.missingCredentials }
        let task = QwenASRRunTask(vocabulary: vocabulary, context: context, vadModel: vadModel, heartbeat: true)
        let url = try QwenASRRunTask.endpoint(workspaceID: credentials.workspaceID)
        let socket = URLSessionSpeakerSocket(url: url,
            headers: ["Authorization": "Bearer \(credentials.apiKey)"])
        return QwenASRConnection(socket: socket, runTask: try task.messageData(), finishTask: try task.finishTaskData())
    }
}
