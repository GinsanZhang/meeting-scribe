import CryptoKit
import Foundation

/// Creates a signed URL without making a request or persisting credentials.
public enum TencentSpeakerStreamRequest {
    public enum RequestError: Error, Equatable { case invalidConfiguration }

    public static func url(appID: String, secretID: String, secretKey: String, voiceID: String, timestamp: Int64, nonce: Int64) throws -> URL {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !appID.isEmpty, appID.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) && $0.isASCII }),
              !secretID.isEmpty, secretID.unicodeScalars.allSatisfy(safe.contains), !secretKey.isEmpty,
              !voiceID.isEmpty, voiceID.utf8.count <= 128, voiceID.unicodeScalars.allSatisfy(safe.contains),
              timestamp > 0, timestamp <= Int64.max - 600, nonce > 0, nonce < 10_000_000_000 else {
            throw RequestError.invalidConfiguration
        }
        let path = "asr.cloud.tencent.com/asr/v2/\(appID)"
        let query = "engine_model_type=16k_zh_en_speaker_2.0&expired=\(timestamp + 600)&nonce=\(nonce)&secretid=\(secretID)&timestamp=\(timestamp)&voice_format=1&voice_id=\(voiceID)"
        let signature = Data(HMAC<Insecure.SHA1>.authenticationCode(for: Data("\(path)?\(query)".utf8), using: SymmetricKey(data: Data(secretKey.utf8)))).base64EncodedString()
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded = signature.addingPercentEncoding(withAllowedCharacters: unreserved),
              let result = URL(string: "wss://\(path)?\(query)&signature=\(encoded)") else { throw RequestError.invalidConfiguration }
        return result
    }
}
