import Foundation
import MeetingScribeCore

/// Reads settings for every new request; keys are used only in the HTTP header.
struct SettingsAssistantModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        let selection = await MainActor.run {
            let provider = SummaryProvider(rawValue: UserDefaults.standard.string(forKey: SettingsKey.summaryProvider) ?? "") ?? .ollama
            let key: String
            switch provider {
            case .ollama: key = SettingsKey.ollamaModel
            case .openRouter: key = SettingsKey.openRouterModel
            case .siliconFlow: key = SettingsKey.siliconFlowModel
            }
            let name = UserDefaults.standard.string(forKey: key) ?? provider.defaultModel
            let qaURL = Bundle.main.bundleIdentifier?.hasPrefix("com.meeting-scribe.qa") == true
                ? (Bundle.main.object(forInfoDictionaryKey: "MeetingScribeOllamaURL") as? String).flatMap(URL.init(string:)) : nil
            return (provider: provider, model: name, localURL: qaURL ?? URL(string: "http://localhost:11434/api/chat")!)
        }
        let endpoint: AssistantEndpoint
        if selection.provider == .ollama { endpoint = .ollama(selection.localURL) }
        else {
            let account = selection.provider.rawValue
            let key = await Task.detached { KeychainStore.read(account: account) }.value
            guard let key, !key.isEmpty else { throw SummaryError.missingAPIKey(provider: selection.provider.displayName) }
            endpoint = .chatCompletions(selection.provider.chatCompletionsURL!, apiKey: key)
        }
        try Task.checkCancellation()
        let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: endpoint, model: selection.model))
        return try await model.generate(context)
    }
}
