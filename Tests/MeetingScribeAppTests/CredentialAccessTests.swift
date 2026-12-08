import Foundation
import Testing
import MeetingScribeCore
@testable import MeetingScribe

@Test func localCredentialsPersistAcrossReopeningAndDeleteIndependently() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalCredentialStore(directory: directory)
    #expect(store.status(account: "alpha") == .absent)
    try #require(store.save("fixture-one", account: "alpha"))
    try #require(store.save("fixture-two", account: "beta"))
    let reopened = LocalCredentialStore(directory: directory)
    #expect(reopened.read(account: "alpha") == "fixture-one")
    try #require(reopened.save("fixture-updated", account: "alpha"))
    #expect(store.read(account: "alpha") == "fixture-updated")
    try #require(reopened.delete(account: "alpha"))
    #expect(store.status(account: "alpha") == .absent)
    #expect(store.read(account: "beta") == "fixture-two")
    let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
}

@Test func anUnresponsiveKeychainReadReturnsAnActionableTimeout() async throws {
    let reader = CredentialReader(timeout: 0.05) { _ in
        Thread.sleep(forTimeInterval: 2)
        return "synthetic-key"
    }
    let start = ContinuousClock.now
    do {
        _ = try await reader.read(account: "synthetic")
        Issue.record("钥匙串超时不应被当作成功读取")
    } catch CredentialReader.Error.timedOut {
        #expect(errorDescriptionForCredentialTimeout().contains("本地服务配置"))
    }
    #expect(start.duration(to: .now) < .seconds(1))
}

@Test func transcriptionPreparationStopsWhenCredentialLookupTimesOut() async throws {
    let reader = CredentialReader(timeout: 0.05) { _ in
        Thread.sleep(forTimeInterval: 2)
        return "synthetic-key"
    }
    let transport = CredentialTestTransport()
    let recognizer = SiliconFlowSpeechRecognizer(apiKeyProvider: { try await reader.read(account: "synthetic") }, transport: transport)
    await #expect(throws: CredentialReader.Error.timedOut) { try await recognizer.prepare() }
    #expect(await transport.calls == 0)
}

private actor CredentialTestTransport: TranscriptionHTTPTransport {
    private(set) var calls = 0
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        throw URLError(.cannotConnectToHost)
    }
}

private func errorDescriptionForCredentialTimeout() -> String {
    CredentialReader.Error.timedOut.localizedDescription
}

@Test func unavailableCredentialStatusIsNotReportedAsAnAbsentKey() async throws {
    let checker = CredentialStatusChecker(timeout: 0.05) { _ in
        Thread.sleep(forTimeInterval: 2)
        return .present
    }
    let start = ContinuousClock.now
    #expect(await checker.status(account: "synthetic") == .unknown)
    #expect(start.duration(to: .now) < .seconds(1))
    let denied = CredentialStatusChecker(timeout: 1) { _ in .unknown }
    #expect(await denied.status(account: "synthetic") == .unknown)
    let absent = CredentialStatusChecker(timeout: 1) { _ in .absent }
    #expect(await absent.status(account: "synthetic") == .absent)
}

@Test func repeatedTimedOutReadsShareTheSamePendingKeychainOperation() async throws {
    let counter = CredentialLookupCounter()
    // Keep enough headroom for the Swift test runner to schedule the deadline
    // task under the full parallel suite; the lookup itself remains well past
    // the deadline so this still exercises timeout coalescing.
    let reader = CredentialReader(timeout: 0.1) { _ in
        counter.increment()
        Thread.sleep(forTimeInterval: 2)
        return "synthetic-key"
    }
    for _ in 0..<3 {
        await #expect(throws: CredentialReader.Error.timedOut) { _ = try await reader.read(account: "synthetic") }
    }
    #expect(counter.value == 1)
}

private final class CredentialLookupCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

@Test func changingAKeyInvalidatesAnyEarlierInFlightRead() async throws {
    let counter = CredentialLookupCounter()
    let reader = CredentialReader(timeout: 1) { _ in
        counter.increment()
        let call = counter.value
        if call == 1 { Thread.sleep(forTimeInterval: 0.2); return "old-synthetic-key" }
        return "new-synthetic-key"
    }
    let old = Task { try await reader.read(account: "synthetic") }
    while counter.value == 0 { try await Task.sleep(for: .milliseconds(5)) }
    await reader.invalidate(account: "synthetic")
    let current = try await reader.read(account: "synthetic")
    #expect(current == "new-synthetic-key")
    await #expect(throws: CredentialReader.Error.changed) { _ = try await old.value }
}
