import Foundation

enum LocalModelFiles {
    static func directory() throws -> URL {
        let root: URL
        if Bundle.main.bundleIdentifier?.hasPrefix("com.meeting-scribe.qa") == true {
            root = URL(fileURLWithPath: "/private/tmp/meeting-scribe-qa-models")
        } else {
            root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("com.meeting-scribe.app/Models")
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
