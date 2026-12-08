import Foundation

enum SummaryError: Error, LocalizedError {
    case missingAPIKey(provider: String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider): "请先在设置里填写 \(provider) 的 API Key"
        case .badResponse: "总结服务配置无效，请检查服务设置。"
        }
    }
}
