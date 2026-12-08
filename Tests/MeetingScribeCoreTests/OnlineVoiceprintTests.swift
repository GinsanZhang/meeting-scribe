import Foundation
import Testing
import MeetingScribeCore

@Test func interruptedVoiceprintEnrollmentDoesNotClaimTheCloudRegistrationFailed() async throws {
    let service = TencentVoiceprintService(credentials: TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "test-secret"), transport: InterruptedVoiceprintTransport())
    await #expect(throws: TencentVoiceprintService.ServiceError.enrollmentOutcomeUnknown) {
        _ = try await service.enroll(samples: [Float](repeating: 0.2, count: 48_000), groupID: "meeting_scribe", nickname: "测试")
    }
    #expect(TencentVoiceprintService.ServiceError.enrollmentOutcomeUnknown.localizedDescription.contains("云端"))
}

private struct InterruptedVoiceprintTransport: TranscriptionHTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.timedOut) }
}

@Test func voiceprintEnrollmentSendsOnlyExplicitlyProvidedAudioAndReturnsTheRemoteID() async throws {
    let transport = VoiceprintHTTPFixture(response: #"{"Response":{"Data":{"VoicePrintId":"voice-123","SpeakerNick":"测试"},"RequestId":"request"}}"#)
    let service = TencentVoiceprintService(credentials: TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "test-secret"), transport: transport, currentTimestamp: { 1_700_000_000 })
    let id = try await service.enroll(samples: [Float](repeating: 0.2, count: 48_000), groupID: "meeting_scribe", nickname: "测试")
    #expect(id == "voice-123")
    let request = try #require(await transport.request)
    #expect(request.url?.host == "asr.tencentcloudapi.com")
    #expect(request.value(forHTTPHeaderField: "X-TC-Action") == "VoicePrintEnroll")
    #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("TC3-HMAC-SHA256 Credential=test-id/") == true)
    #expect(request.value(forHTTPHeaderField: "Authorization")?.hasSuffix("Signature=d65ff798738c83c1168ea60f12b0c990c69a593daa474322aaeae761bdd18562") == true)
    let body = try #require(request.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["VoiceFormat"] as? Int == 0)
    #expect(json["SampleRate"] as? Int == 16_000)
    #expect(json["QualityCheck"] as? Bool == true)
    #expect(Data(base64Encoded: try #require(json["Data"] as? String))?.count == 96_000)
}

@Test func voiceprintEnrollmentRejectsShortOrSilentAudioBeforeUploading() async throws {
    let transport = VoiceprintHTTPFixture(response: "{}")
    let service = TencentVoiceprintService(credentials: TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "test-secret"), transport: transport)
    await #expect(throws: TencentVoiceprintService.ServiceError.invalidAudio) {
        _ = try await service.enroll(samples: [Float](repeating: 0.2, count: 16_000), groupID: "meeting_scribe", nickname: "测试")
    }
    await #expect(throws: TencentVoiceprintService.ServiceError.invalidAudio) {
        _ = try await service.enroll(samples: [Float](repeating: 0, count: 48_000), groupID: "meeting_scribe", nickname: "测试")
    }
    #expect(await transport.request == nil)
}

@Test func voiceprintMatchesRemainCandidatesUntilTheUserConfirmsThem() async throws {
    let transport = VoiceprintHTTPFixture(response: #"{"Response":{"Data":{"VerifyTops":[{"Score":"91.5","VoicePrintId":"voice-123","SpeakerId":"测试"}]},"RequestId":"request"}}"#)
    let service = TencentVoiceprintService(credentials: TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "test-secret"), transport: transport)
    let matches = try await service.match(samples: [Float](repeating: 0.2, count: 48_000), groupID: "meeting_scribe")
    let match = try #require(matches.first)
    #expect(match.voiceprintID == "voice-123")
    #expect(match.score == 91.5)
    #expect(match.requiresConfirmation)
    #expect(await transport.request?.value(forHTTPHeaderField: "X-TC-Action") == "VoicePrintGroupVerify")
}

@Test func deletingAVoiceprintRequiresConfirmationFromTheRemoteService() async throws {
    let transport = VoiceprintHTTPFixture(response: #"{"Response":{"Error":{"Code":"InternalError","Message":"failed"},"RequestId":"request"}}"#)
    let service = TencentVoiceprintService(credentials: TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "test-secret"), transport: transport)
    await #expect(throws: TencentVoiceprintService.ServiceError.serviceFailure) { try await service.delete(voiceprintID: "voice-123") }
    #expect(await transport.request?.value(forHTTPHeaderField: "X-TC-Action") == "VoicePrintDelete")
}

@Test func deletingAVoiceprintVerifiesTheReturnedID() async throws {
    let transport = VoiceprintHTTPFixture(response: #"{"Response":{"Data":{"VoicePrintId":"different-id"},"RequestId":"request"}}"#)
    let service = TencentVoiceprintService(credentials: TencentSpeakerCredentials(appID: "123456", secretID: "test-id", secretKey: "test-secret"), transport: transport)
    await #expect(throws: TencentVoiceprintService.ServiceError.invalidResponse) { try await service.delete(voiceprintID: "voice-123") }
}

private actor VoiceprintHTTPFixture: TranscriptionHTTPTransport {
    let response: String
    var request: URLRequest?
    init(response: String) { self.response = response }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        self.request = request
        return (Data(response.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
