import Foundation
import MeetingScribeCore

struct CredentialStatusChecker: Sendable {
    let timeout: TimeInterval
    let lookup: @Sendable (String) -> CredentialStatus

    init(timeout: TimeInterval = 5, lookup: @escaping @Sendable (String) -> CredentialStatus = { LocalCredentialStore.shared.status(account: $0) }) {
        self.timeout = timeout
        self.lookup = lookup
    }

    func status(account: String) async -> CredentialStatus {
        let lookup = lookup
        return (try? await AsyncDeadline.run(timeout: timeout, timeoutError: CredentialReader.Error.timedOut) {
            await Task.detached { lookup(account) }.value
        }) ?? .unknown
    }
}

struct CredentialReader: Sendable {
    enum Error: LocalizedError, Equatable {
        case timedOut, changed
        var errorDescription: String? {
            switch self {
            case .timedOut: "读取本地服务配置超时，请重试。"
            case .changed: "服务密钥已更新，请重试当前操作。"
            }
        }
    }

    let timeout: TimeInterval
    let lookup: @Sendable (String) -> String?
    private let registry: CredentialLookupRegistry
    private static let sharedRegistry = CredentialLookupRegistry()

    init(timeout: TimeInterval = 5) {
        self.timeout = timeout
        self.lookup = { LocalCredentialStore.shared.read(account: $0) }
        self.registry = Self.sharedRegistry
    }

    init(timeout: TimeInterval = 5, lookup: @escaping @Sendable (String) -> String?) {
        self.timeout = timeout
        self.lookup = lookup
        self.registry = CredentialLookupRegistry()
    }

    func read(account: String) async throws -> String? {
        let lookup = lookup
        let registry = registry
        return try await AsyncDeadline.run(timeout: timeout, timeoutError: Error.timedOut) {
            try Task.checkCancellation()
            let (generation, task) = await registry.task(for: account, lookup: lookup)
            let value = await task.value
            try Task.checkCancellation()
            guard await registry.isCurrent(generation, for: account) else { throw Error.changed }
            return value
        }
    }

    func invalidate(account: String) async { await registry.invalidate(account: account) }

    func tencentCredentials() async throws -> TencentSpeakerCredentials? {
        guard let appID = try await read(account: SettingsKey.tencentAppID),
              let secretID = try await read(account: SettingsKey.tencentSecretID),
              let secretKey = try await read(account: SettingsKey.tencentSecretKey) else { return nil }
        return TencentSpeakerCredentials(appID: appID, secretID: secretID, secretKey: secretKey)
    }

    func qwenCredentials() async throws -> QwenASRCredentials? {
        guard let apiKey = try await read(account: SettingsKey.qwenAPIKey) else { return nil }
        let workspaceID = try await read(account: SettingsKey.qwenWorkspaceID) ?? ""
        return QwenASRCredentials(apiKey: apiKey, workspaceID: workspaceID)
    }
}

private actor CredentialLookupRegistry {
    private var active: [String: (UUID, Task<String?, Never>)] = [:]
    private var generations: [String: Int] = [:]

    func task(for account: String, lookup: @escaping @Sendable (String) -> String?) -> (Int, Task<String?, Never>) {
        let generation = generations[account, default: 0]
        if let current = active[account] { return (generation, current.1) }
        let id = UUID()
        let task = Task.detached { lookup(account) }
        active[account] = (id, task)
        Task {
            _ = await task.value
            if active[account]?.0 == id { active[account] = nil }
        }
        return (generation, task)
    }

    func isCurrent(_ generation: Int, for account: String) -> Bool { generations[account, default: 0] == generation }
    func invalidate(account: String) {
        generations[account, default: 0] += 1
        active[account] = nil
    }
}
