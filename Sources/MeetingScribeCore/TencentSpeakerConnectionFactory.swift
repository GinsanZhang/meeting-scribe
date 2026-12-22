import Foundation

public struct TencentSpeakerCredentials: Sendable {
    public let appID: String
    public let secretID: String
    public let secretKey: String
    public init(appID: String, secretID: String, secretKey: String) {
        self.appID = appID; self.secretID = secretID; self.secretKey = secretKey
    }
}

/// Creates distinct authenticated connections per source; it never connects
/// until the recording session explicitly starts an online stream.
public actor TencentSpeakerConnectionFactory: OnlineSpeakerConnectionFactory {
    public enum ConfigurationError: LocalizedError, Equatable {
        case missingCredentials, invalidCredentials
        public var errorDescription: String? {
            switch self {
            case .missingCredentials: "请先配置腾讯云 AppID、SecretId 和 SecretKey。"
            case .invalidCredentials: "腾讯云配置格式不正确，请检查 AppID 和密钥。"
            }
        }
    }
    private let credentialsProvider: @Sendable () async throws -> TencentSpeakerCredentials?
    private var credentials: TencentSpeakerCredentials?

    public init(credentialsProvider: @escaping @Sendable () async throws -> TencentSpeakerCredentials?) {
        self.credentialsProvider = credentialsProvider
    }

    public func prepare() async throws {
        credentials = nil
        try Task.checkCancellation()
        guard let value = try await credentialsProvider(),
              !value.appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.secretID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConfigurationError.missingCredentials
        }
        try Task.checkCancellation()
        do {
            _ = try TencentSpeakerStreamRequest.url(appID: value.appID, secretID: value.secretID,
                secretKey: value.secretKey, voiceID: UUID().uuidString,
                timestamp: Int64(Date().timeIntervalSince1970), nonce: 1)
        } catch { throw ConfigurationError.invalidCredentials }
        credentials = value
    }

    public func makeConnection(for source: AudioSource) async throws -> any OnlineTranscriptConnection {
        guard let credentials else { throw ConfigurationError.missingCredentials }
        let voiceID = UUID().uuidString
        let url = try TencentSpeakerStreamRequest.url(appID: credentials.appID, secretID: credentials.secretID,
            secretKey: credentials.secretKey, voiceID: voiceID, timestamp: Int64(Date().timeIntervalSince1970),
            nonce: Int64.random(in: 1..<10_000_000_000))
        return OnlineSpeakerConnection(socket: URLSessionSpeakerSocket(url: url), voiceID: voiceID)
    }
}
