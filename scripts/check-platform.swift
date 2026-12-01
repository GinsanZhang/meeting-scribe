import Foundation

/// Native OS smoke checks. Uses synthetic credentials in a disposable namespace.
@main struct PlatformChecks {
    enum Failure: Error { case keychainRoundTrip, invalidDeviceUID }
    static func main() throws {
        let inputs = AudioInputDevices.available()
        guard inputs.allSatisfy({ !$0.id.isEmpty }) else { throw Failure.invalidDeviceUID }
        print("Input devices:", inputs.count, "; default available:", AudioInputDevices.defaultName() != nil)
        let vault = KeychainVault(service: "com.meeting-scribe.test." + UUID().uuidString)
        let account = "synthetic-fixture"
        defer { _ = vault.delete(account: account) }
        guard vault.save("synthetic-first", account: account),
              vault.contains(account: account), vault.read(account: account) == "synthetic-first",
              vault.save("synthetic-replacement", account: account), vault.read(account: account) == "synthetic-replacement",
              vault.delete(account: account), !vault.contains(account: account) else { throw Failure.keychainRoundTrip }
        print("Isolated synthetic Keychain save/replace/read/delete passed. No credential values logged.")
    }
}
