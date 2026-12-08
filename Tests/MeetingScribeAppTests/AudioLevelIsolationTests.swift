import Combine
import Foundation
import Testing
@testable import MeetingScribe

@MainActor @Test func liveAudioLevelsDoNotInvalidateTheWholeMeetingSession() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = MeetingSession(storageDirectory: root)
    var sessionChanges = 0
    var meterChanges = 0
    let sessionObserver = session.objectWillChange.sink { sessionChanges += 1 }
    let meterObserver = session.audioLevels.objectWillChange.sink { meterChanges += 1 }
    for index in 0..<100 {
        session.audioLevels.levels[.microphone] = Float(index) / 100
    }
    #expect(sessionChanges == 0)
    #expect(meterChanges == 100)
    withExtendedLifetime((sessionObserver, meterObserver)) {}
}
