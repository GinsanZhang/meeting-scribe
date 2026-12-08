import CryptoKit
import Foundation

/// Explicitly invoked cloud voiceprint operations. No meeting audio is read here.
public struct TencentVoiceprintService: Sendable, RemoteVoiceEnrolling, RemoteVoiceMatching {
    public typealias Candidate = RemoteVoiceMatch
    public enum ServiceError: LocalizedError, Equatable {
        case invalidAudio, invalidConfiguration, serviceFailure, invalidResponse, enrollmentOutcomeUnknown
        public var errorDescription: String? {
            switch self {
            case .invalidAudio: "声纹参考需要 3 至 30 秒的有效音频。"
            case .invalidConfiguration: "声纹服务配置或联系人名称无效。"
            case .serviceFailure: "声纹服务请求失败，请检查服务配置和网络后重试。"
            case .invalidResponse: "声纹服务返回内容无法解析，请重试。"
            case .enrollmentOutcomeUnknown: "无法确认声纹是否已在云端创建。请先检查云端声纹列表，避免重复注册。"
            }
        }
    }
    private let credentials: TencentSpeakerCredentials
    public var providerAccount: String { credentials.appID }
    private let transport: any TranscriptionHTTPTransport
    private let currentTimestamp: @Sendable () -> Int64
    public init(credentials: TencentSpeakerCredentials, transport: any TranscriptionHTTPTransport = URLSessionTranscriptionTransport(),
                currentTimestamp: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }) {
        self.credentials = credentials; self.transport = transport; self.currentTimestamp = currentTimestamp
    }

    public func enroll(samples: [Float], groupID: String, nickname: String) async throws -> String {
        let audio = try Self.audio(samples)
        guard Self.validGroup(groupID), !nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              nickname.utf8.count <= 32 else { throw ServiceError.invalidConfiguration }
        do {
            let payload = try await call(action: "VoicePrintEnroll", fields: ["VoiceFormat": 0, "SampleRate": 16_000,
                "Data": audio, "GroupId": groupID, "SpeakerNick": nickname, "QualityCheck": true])
            guard let id = payload["VoicePrintId"] as? String, !id.isEmpty else { throw ServiceError.enrollmentOutcomeUnknown }
            return id
        } catch ServiceError.invalidConfiguration {
            throw ServiceError.invalidConfiguration
        } catch {
            // A failed or unreadable response does not prove the server did not create a voiceprint.
            throw ServiceError.enrollmentOutcomeUnknown
        }
    }

    public func match(samples: [Float], groupID: String) async throws -> [Candidate] {
        let audio = try Self.audio(samples)
        guard Self.validGroup(groupID) else { throw ServiceError.invalidConfiguration }
        let payload = try await call(action: "VoicePrintGroupVerify", fields: ["VoiceFormat": 0, "SampleRate": 16_000,
            "Data": audio, "GroupId": groupID, "TopN": 3])
        guard let values = payload["VerifyTops"] as? [[String: Any]] else { throw ServiceError.invalidResponse }
        return try values.map { item in
            guard let id = item["VoicePrintId"] as? String, !id.isEmpty,
                  let value = item["Score"] as? String, let score = Double(value), score.isFinite, (0...100).contains(score) else {
                throw ServiceError.invalidResponse
            }
            return Candidate(voiceprintID: id, score: score)
        }
    }

    public func delete(voiceprintID: String) async throws {
        guard !voiceprintID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ServiceError.invalidConfiguration }
        let payload = try await call(action: "VoicePrintDelete", fields: ["VoicePrintId": voiceprintID, "DelMod": 0])
        guard payload["VoicePrintId"] as? String == voiceprintID else { throw ServiceError.invalidResponse }
    }

    private static func validGroup(_ groupID: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_")
        return !groupID.isEmpty && groupID.utf8.count <= 128 && groupID.unicodeScalars.allSatisfy(allowed.contains)
    }

    private static func audio(_ samples: [Float]) throws -> String {
        guard (48_000...480_000).contains(samples.count), samples.allSatisfy(\.isFinite),
              samples.contains(where: { abs($0) > 0.000_01 }) else { throw ServiceError.invalidAudio }
        var pcm = Data(capacity: samples.count * 2)
        for sample in samples {
            let value = Int16(max(-32768, min(32767, Int((max(-1, min(1, sample)) * 32768).rounded()))))
            let bits = UInt16(bitPattern: value)
            pcm.append(UInt8(truncatingIfNeeded: bits)); pcm.append(UInt8(truncatingIfNeeded: bits >> 8))
        }
        return pcm.base64EncodedString()
    }

    private func call(action: String, fields: [String: Any]) async throws -> [String: Any] {
        guard !credentials.secretID.isEmpty, !credentials.secretKey.isEmpty else { throw ServiceError.invalidConfiguration }
        let body = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        let request = try Self.request(action: action, body: body, credentials: credentials, timestamp: currentTimestamp())
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else { throw ServiceError.serviceFailure }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseObject = root["Response"] as? [String: Any] else { throw ServiceError.invalidResponse }
        if responseObject["Error"] != nil { throw ServiceError.serviceFailure }
        guard let payload = responseObject["Data"] as? [String: Any] else { throw ServiceError.invalidResponse }
        return payload
    }

    private static func request(action: String, body: Data, credentials: TencentSpeakerCredentials, timestamp: Int64) throws -> URLRequest {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
        let host = "asr.tencentcloudapi.com"
        let contentType = "application/json; charset=utf-8"
        let signedHeaders = "content-type;host"
        let canonicalHeaders = "content-type:\(contentType)\nhost:\(host)\n"
        let canonical = "POST\n/\n\n\(canonicalHeaders)\n\(signedHeaders)\n\(hex(SHA256.hash(data: body)))"
        let scope = "\(date)/asr/tc3_request"
        let stringToSign = "TC3-HMAC-SHA256\n\(timestamp)\n\(scope)\n\(hex(SHA256.hash(data: Data(canonical.utf8))))"
        let dateKey = hmac(key: Data("TC3\(credentials.secretKey)".utf8), value: date)
        let serviceKey = hmac(key: dateKey, value: "asr")
        let signingKey = hmac(key: serviceKey, value: "tc3_request")
        let signature = hex(hmac(key: signingKey, value: stringToSign))
        guard let url = URL(string: "https://\(host)/") else { throw ServiceError.invalidConfiguration }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"; request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(action, forHTTPHeaderField: "X-TC-Action")
        request.setValue("2019-06-14", forHTTPHeaderField: "X-TC-Version")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-TC-Timestamp")
        request.setValue("TC3-HMAC-SHA256 Credential=\(credentials.secretID)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)", forHTTPHeaderField: "Authorization")
        return request
    }
    private static func hmac(key: Data, value: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: SymmetricKey(data: key)))
    }
    private static func hex<T: Sequence>(_ bytes: T) -> String where T.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
