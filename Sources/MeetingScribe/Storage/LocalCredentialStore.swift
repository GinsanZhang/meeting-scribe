import Foundation

/// Application-owned credentials, isolated from meeting archives and preferences.
final class LocalCredentialStore: @unchecked Sendable {
    static let shared = LocalCredentialStore(directory: {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let identifier = Bundle.main.bundleIdentifier ?? "com.meeting-scribe.app"
        return base.appendingPathComponent(identifier).appendingPathComponent("Credentials")
    }())

    private let directory: URL
    private let lock = NSLock()
    private var file: URL { directory.appendingPathComponent("providers.json") }

    init(directory: URL) { self.directory = directory }

    func read(account: String) -> String? {
        lock.withLock { try? load()[account] }
    }

    func status(account: String) -> CredentialStatus {
        lock.withLock {
            do { return try load()[account] == nil ? .absent : .present }
            catch { return .unknown }
        }
    }

    func save(_ secret: String, account: String) -> Bool {
        update { $0[account] = secret }
    }

    func delete(account: String) -> Bool {
        update { $0[account] = nil }
    }

    private func load() throws -> [String: String] {
        do { return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
    }

    private func update(_ edit: (inout [String: String]) -> Void) -> Bool {
        lock.withLock {
            do {
                var values = try load()
                edit(&values)
                let manager = FileManager.default
                try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
                try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
                try JSONEncoder().encode(values).write(to: file, options: .atomic)
                return true
            } catch { return false }
        }
    }
}
