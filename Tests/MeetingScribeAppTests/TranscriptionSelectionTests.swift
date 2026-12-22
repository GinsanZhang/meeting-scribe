import Testing
@testable import MeetingScribe

@Test func transcriptionSelectionKeepsExistingOnlineDefaultAndAllowsTencentExplicitly() {
    #expect(TranscriptionProvider.active(for: nil) == .online)
    #expect(TranscriptionProvider.active(for: "local") == .online)
    #expect(TranscriptionProvider.active(for: "unexpected") == .online)
    #expect(TranscriptionProvider.active(for: "tencent") == .tencent)
    #expect(TranscriptionProvider.active(for: "qwenASR") == .qwenASR)
}

@Test func assistantSelectionFallsBackToAnOnlineModelForLegacyAndEmptySettings() {
    #expect(SummaryProvider.active(for: "ollama") == .siliconFlow)
    #expect(SummaryProvider.active(for: nil) == .siliconFlow)
    #expect(SummaryProvider.active(for: "openRouter") == .openRouter)
    #expect(SummaryProvider.openRouter.selectedModel("  \n") == SummaryProvider.openRouter.defaultModel)
    #expect(SummaryProvider.siliconFlow.selectedModel(nil) == SummaryProvider.siliconFlow.defaultModel)
    #expect(SummaryProvider.openRouter.selectedModel("  provider/model  ") == "provider/model")
}

@Test func providerChoicesExposeOnlyOnlineServices() {
    #expect(TranscriptionProvider.allCases.map(\.rawValue) == ["online", "tencent", "qwenASR"])
    #expect(SummaryProvider.allCases.map(\.rawValue) == ["openRouter", "siliconFlow"])
}
