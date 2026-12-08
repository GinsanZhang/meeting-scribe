import Foundation

/// Select a quiet 100 ms interval in the final two seconds of a full window.
enum TranscriptionWindowing {
    static func quietBoundary(in samples: [Float]) -> Int {
        guard samples.count >= 96_000 else { return samples.count }
        let width = 1_600
        var bestEnergy = 0.008 * 0.008
        var boundary = 96_000
        for start in stride(from: 64_000, through: 94_400, by: width) {
            let energy = samples[start..<(start + width)].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(width)
            if energy <= bestEnergy { bestEnergy = energy; boundary = start + width / 2 }
        }
        return boundary
    }
}

/// Errors surfaced before or during an online transcription request.
public enum CloudTranscriptionError: Error, LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case networkUnavailable
    case timedOut
    case http(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "未设置在线转录 API Key，请在设置中保存硅基流动密钥。"
        case .networkUnavailable: return "暂时无法连接在线转录服务，录音会继续，请稍后回听未转录片段。"
        case .timedOut: return "在线转录响应超时，录音会继续，请稍后回听未转录片段。"
        case .http(let status): return "在线转录请求失败（HTTP \(status)），录音会继续。"
        case .invalidResponse: return "在线转录返回的内容无法解析，录音会继续，请稍后回听未转录片段。"
        }
    }
}

/// HTTP seam for online speech recognition. Tests can exercise the request
/// contract without contacting a real provider or uploading meeting audio.
public protocol TranscriptionHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTranscriptionTransport: TranscriptionHTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudTranscriptionError.invalidResponse }
        return (data, http)
    }
}

/// Sends a generated tone through the selected recognizer, never device audio.
public enum TranscriptionConnectionCheck {
    public static func run(using recognizer: any SpeechRecognizing) async throws {
        try await recognizer.prepare()
        try Task.checkCancellation()
        let samples = (0..<16_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16_000) * 0.03) }
        _ = try await recognizer.recognize(samples)
    }
}

/// SiliconFlow's OpenAI-compatible transcription endpoint. Each recording window
/// is uploaded as a short 16 kHz mono WAV and returned as one domain speech
/// segment; the recorder still owns source timing and persistence.
public actor SiliconFlowSpeechRecognizer: SpeechRecognizing {
    public static let modelID = "Qwen/Qwen3-ASR-1.7B"
    public static let supportedModels = [modelID, "FunAudioLLM/SenseVoiceSmall", "TeleAI/TeleSpeechASR"]
    public static let endpoint = URL(string: "https://api.siliconflow.cn/v1/audio/transcriptions")!

    public let contextLookback: TimeInterval = 0
    public let requiresNonOverlappingWindows = true
    private var apiKey: String?
    private let apiKeyProvider: (@Sendable () async throws -> String?)?
    private let endpoint: URL
    private let transport: any TranscriptionHTTPTransport
    private let selectedModelID: String
    private let requestTimeout: TimeInterval

    public init(
        apiKey: String?,
        modelID: String = SiliconFlowSpeechRecognizer.modelID,
        endpoint: URL = SiliconFlowSpeechRecognizer.endpoint,
        transport: any TranscriptionHTTPTransport = URLSessionTranscriptionTransport(),
        requestTimeout: TimeInterval = 30
    ) {
        self.apiKey = apiKey
        self.apiKeyProvider = nil
        self.selectedModelID = modelID
        self.endpoint = endpoint
        self.transport = transport
        self.requestTimeout = requestTimeout.isFinite && requestTimeout > 0 ? requestTimeout : 30
    }

    public init(
        apiKeyProvider: @escaping @Sendable () async throws -> String?,
        modelID: String = SiliconFlowSpeechRecognizer.modelID,
        endpoint: URL = SiliconFlowSpeechRecognizer.endpoint,
        transport: any TranscriptionHTTPTransport = URLSessionTranscriptionTransport(),
        requestTimeout: TimeInterval = 30
    ) {
        self.apiKey = nil
        self.apiKeyProvider = apiKeyProvider
        self.selectedModelID = modelID
        self.endpoint = endpoint
        self.transport = transport
        self.requestTimeout = requestTimeout.isFinite && requestTimeout > 0 ? requestTimeout : 30
    }

    public func prepare() async throws {
        try Task.checkCancellation()
        if apiKey == nil, let apiKeyProvider {
            let loaded = try await apiKeyProvider()
            try Task.checkCancellation()
            apiKey = loaded
        }
        guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudTranscriptionError.missingAPIKey
        }
    }

    public func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        try await prepare()
        guard let apiKey else { throw CloudTranscriptionError.missingAPIKey }
        let wav = Self.wav(samples: samples, sampleRate: 16_000)
        let boundary = "MeetingScribe-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipart(boundary: boundary, model: selectedModelID, wav: wav)

        let data: Data
        let response: HTTPURLResponse
        let preparedRequest = request
        let transport = transport
        do {
            (data, response) = try await AsyncDeadline.run(timeout: requestTimeout, timeoutError: CloudTranscriptionError.timedOut) {
                try await transport.send(preparedRequest)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CloudTranscriptionError {
            throw error
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .timedOut { throw CloudTranscriptionError.timedOut }
            throw CloudTranscriptionError.networkUnavailable
        } catch {
            throw CloudTranscriptionError.networkUnavailable
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CloudTranscriptionError.http(response.statusCode)
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw CloudTranscriptionError.invalidResponse
        }
        let text = decoded.text.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let duration = Double(samples.count) / 16_000
        return [RecognizedSpeech(text: text, start: 0, end: duration)]
    }

    private struct Response: Decodable { let text: String }

    private static func multipart(boundary: String, model: String, wav: Data) -> Data {
        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
        append("\(model)\r\n")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"meeting-window.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(wav)
        append("\r\n--\(boundary)--\r\n")
        return body
    }

    private static func wav(samples: [Float], sampleRate: Int) -> Data {
        var data = Data()
        let byteCount = UInt32(samples.count * 2)
        func u16(_ value: UInt16) { data.append(contentsOf: withUnsafeBytes(of: value.littleEndian) { Array($0) }) }
        func u32(_ value: UInt32) { data.append(contentsOf: withUnsafeBytes(of: value.littleEndian) { Array($0) }) }
        func tag(_ value: String) { data.append(Data(value.utf8)) }
        tag("RIFF"); u32(36 + byteCount); tag("WAVE")
        tag("fmt "); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        tag("data"); u32(byteCount)
        for sample in samples {
            let clipped = max(-1, min(1, sample))
            u16(UInt16(bitPattern: Int16(clipped * 32_767)))
        }
        return data
    }
}
