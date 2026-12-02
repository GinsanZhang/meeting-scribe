import Foundation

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
        case .networkUnavailable: return "暂时无法连接在线转录服务，录音会继续并可稍后重试。"
        case .timedOut: return "在线转录响应超时，录音会继续并可稍后重试。"
        case .http(let status): return "在线转录请求失败（HTTP \(status)），录音会继续。"
        case .invalidResponse: return "在线转录返回的内容无法解析，录音会继续并可稍后重试。"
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

/// SiliconFlow's OpenAI-compatible Qwen3-ASR endpoint. Each recording window
/// is uploaded as a short 16 kHz mono WAV and returned as one domain speech
/// segment; the recorder still owns source timing and persistence.
public actor SiliconFlowSpeechRecognizer: SpeechRecognizing {
    public static let modelID = "Qwen/Qwen3-ASR-1.7B"
    public static let endpoint = URL(string: "https://api.siliconflow.cn/v1/audio/transcriptions")!

    public let contextLookback: TimeInterval = 0
    private let apiKey: String?
    private let endpoint: URL
    private let transport: any TranscriptionHTTPTransport

    public init(
        apiKey: String?,
        endpoint: URL = SiliconFlowSpeechRecognizer.endpoint,
        transport: any TranscriptionHTTPTransport = URLSessionTranscriptionTransport()
    ) {
        self.apiKey = apiKey
        self.endpoint = endpoint
        self.transport = transport
    }

    public func prepare() async throws {
        guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudTranscriptionError.missingAPIKey
        }
    }

    public func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        try await prepare()
        guard let apiKey else { throw CloudTranscriptionError.missingAPIKey }
        let wav = Self.wav(samples: samples, sampleRate: 16_000)
        let boundary = "MeetingScribe-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipart(boundary: boundary, model: Self.modelID, wav: wav)

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as CloudTranscriptionError {
            throw error
        } catch let error as URLError {
            if error.code == .timedOut { throw CloudTranscriptionError.timedOut }
            throw CloudTranscriptionError.networkUnavailable
        } catch {
            throw CloudTranscriptionError.networkUnavailable
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CloudTranscriptionError.http(response.statusCode)
        }
        guard let text = try? JSONDecoder().decode(Response.self, from: data).text
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return []
        }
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
