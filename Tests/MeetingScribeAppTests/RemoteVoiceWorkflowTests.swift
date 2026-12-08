import Foundation
import Testing
import MeetingScribeCore
@testable import MeetingScribe

@MainActor @Test func rememberingAVoiceUploadsOnlyTheSelectedMeetingClip() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let meetings = root.appendingPathComponent("Meetings")
    let archive = try MeetingArchive(directory: meetings)
    var meeting = MeetingRecord(title: "合成音频", mode: .inPerson)
    meeting.phase = .archived
    let utterance = Utterance(text: "合成发言", start: 1, end: 4, source: .microphone, speaker: .unknown)
    meeting.utterances = [utterance]
    try await archive.save(meeting)
    try await archive.appendAudio([Float](repeating: 0.1, count: 80_000), source: .microphone, at: 0, to: meeting.id)
    let session = MeetingSession(storageDirectory: meetings)
    let contact = try #require(await session.createContact("测试联系人"))
    let service = SyntheticVoiceEnrollment()
    try await session.enrollRemoteVoice(utterance, meetingID: meeting.id, contactID: contact.id, service: service)
    #expect(await service.sampleCount == 48_000)
    #expect(session.remoteVoices.first?.contactID == contact.id)
}

private actor SyntheticVoiceEnrollment: RemoteVoiceEnrolling {
    let providerAccount = "test-account"
    private(set) var sampleCount = 0
    var failDeletion = false
    func enroll(samples: [Float], groupID: String, nickname: String) async throws -> String {
        sampleCount = samples.count
        return "test-voice-id"
    }
    func delete(voiceprintID: String) async throws { if failDeletion { throw URLError(.cannotConnectToHost) } }
    func simulateDeletionFailure() { failDeletion = true }
}

@MainActor @Test func failedRemoteVoiceDeletionKeepsTheVisibleReference() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let meetings = root.appendingPathComponent("Meetings")
    let directory = try SpeakerDirectory(directory: root.appendingPathComponent("Speakers"))
    let contact = try await directory.createContact(name: "测试联系人")
    let voice = try await directory.rememberRemoteVoice(contactID: contact.id, providerAccount: "test-account", remoteID: "test-voice-id", groupID: "meeting_scribe")
    let session = MeetingSession(storageDirectory: meetings)
    await session.refreshContacts()
    let service = SyntheticVoiceEnrollment()
    await service.simulateDeletionFailure()
    await #expect(throws: URLError.self) { try await session.deleteRemoteVoice(voice.id, service: service) }
    #expect(session.remoteVoices.contains { $0.id == voice.id })
}
