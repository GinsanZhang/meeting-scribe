import Foundation
import MeetingScribeCore

/// Reads settings for every new request; keys are used only in the HTTP header.
struct SettingsAssistantModel: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        let selection = await MainActor.run {
            let provider = SummaryProvider.active(for: UserDefaults.standard.string(forKey: SettingsKey.summaryProvider))
            let key: String
            switch provider {
            case .openRouter: key = SettingsKey.openRouterModel
            case .siliconFlow: key = SettingsKey.siliconFlowModel
            }
            let name = provider.selectedModel(UserDefaults.standard.string(forKey: key))
            return (provider: provider, model: name)
        }
        let account = selection.provider.rawValue
        let key = try await CredentialReader().read(account: account)
        guard let key, !key.isEmpty else { throw SummaryError.missingAPIKey(provider: selection.provider.displayName) }
        guard let url = selection.provider.chatCompletionsURL else { throw SummaryError.badResponse }
        let endpoint = AssistantEndpoint.chatCompletions(url, apiKey: key)
        try Task.checkCancellation()
        let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: endpoint, model: selection.model,
            disablesThinking: selection.provider.disablesThinking(for: selection.model)))
        return try await model.generate(context)
    }
}
