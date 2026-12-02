import Foundation
import Testing
import MeetingScribeCore

@Test func onlineTranscriptionSendsA16kMonoWavAndReturnsTheRecognizedWindow() async throws {
    let response = try JSONSerialization.data(withJSONObject: ["text": "线上识别已返回"])
    let transport = FixtureTranscriptionHTTP(data: response)
    let recognizer = SiliconFlowSpeechRecognizer(
        apiKey: "test-only-key",
        transport: transport
    )

    try await recognizer.prepare()
    let result = try await recognizer.recognize([Float](repeating: 0.25, count: 16_000))

    #expect(result.map(\.text) == ["线上识别已返回"])
    #expect(result.first?.start == 0)
    #expect(result.first?.end == 1)
    let request = try #require(await transport.request)
    #expect(request.url?.absoluteString == "https://api.siliconflow.cn/v1/audio/transcriptions")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only-key")
    #expect(request.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data") == true)
    let body = try #require(request.httpBody)
    #expect(String(decoding: body, as: UTF8.self).contains("Qwen/Qwen3-ASR-1.7B"))
    #expect(body.range(of: Data("RIFF".utf8)) != nil)
}

@Test func onlineTranscriptionRequiresAnApiKeyBeforeRecordingStarts() async throws {
    let recognizer = SiliconFlowSpeechRecognizer(apiKey: nil, transport: FixtureTranscriptionHTTP(data: Data()))

    await #expect(throws: CloudTranscriptionError.missingAPIKey) {
        try await recognizer.prepare()
    }
}

private actor FixtureTranscriptionHTTP: TranscriptionHTTPTransport {
    let data: Data
    var request: URLRequest?

    init(data: Data) { self.data = data }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        self.request = request
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
