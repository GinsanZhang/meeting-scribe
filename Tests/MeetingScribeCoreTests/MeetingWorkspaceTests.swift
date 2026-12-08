import Foundation
import Testing
import MeetingScribeCore

@Test func overlappingMicrophoneAndRemoteSpeechAreBothKept() throws {
    var workspace = MeetingWorkspace(title: "产品周会", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    try workspace.append(Utterance(
        text: "我们先确认验收时间", start: 0, end: 4,
        source: .microphone, speaker: .you
    ))
    try workspace.append(Utterance(
        text: "客户希望周一上线", start: 0.5, end: 3,
        source: .system, speaker: .remote
    ))

    #expect(workspace.record.utterances.map(\.text) == ["我们先确认验收时间", "客户希望周一上线"])
}

@Test func aRevisedUtteranceReplacesItsDraftInsteadOfDuplicatingIt() throws {
    var workspace = MeetingWorkspace(title: "修订", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    let id = UUID()
    try workspace.append(Utterance(id: id, text: "先确认", start: 0, end: 1, source: .microphone, speaker: .you))
    try workspace.append(Utterance(id: id, text: "先确认验收时间", start: 0, end: 3, source: .microphone, speaker: .you))

    #expect(workspace.record.utterances.map(\.text) == ["先确认验收时间"])
}

@Test func delayedRemoteSpeechAppearsAtItsOriginalMeetingTime() throws {
    var workspace = MeetingWorkspace(title: "异步音源", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    try workspace.append(Utterance(text: "稍后的麦克风", start: 5, end: 7, source: .microphone, speaker: .you))
    try workspace.append(Utterance(text: "较早的远端", start: 1, end: 3, source: .system, speaker: .remote))
    #expect(workspace.record.utterances.map(\.text) == ["较早的远端", "稍后的麦克风"])
}

@Test func stoppingAllowsTheTailThenClosesTheMeetingToFurtherSpeech() throws {
    var workspace = MeetingWorkspace(title: "收尾", mode: .inPerson)
    let start = Date(timeIntervalSince1970: 1_000)
    try workspace.start(at: start)
    try workspace.requestStop(at: start.addingTimeInterval(8))
    #expect(workspace.record.phase == .finishing)
    try workspace.append(Utterance(text: "最后一句", start: 6, end: 8, source: .microphone, speaker: .you))
    try workspace.complete()
    #expect(workspace.record.phase == .review)
    #expect(workspace.record.startedAt == start)
    #expect(workspace.record.endedAt == start.addingTimeInterval(8))
    #expect(throws: WorkspaceError.notRecording) {
        try workspace.append(Utterance(text: "迟到内容", start: 9, end: 10, source: .microphone, speaker: .you))
    }
}

@Test func invalidSpeechTimesCannotEnterTheMeetingRecord() throws {
    var workspace = MeetingWorkspace(title: "无效时间", mode: .online)
    try workspace.start(at: Date(timeIntervalSince1970: 1_000))
    let ranges: [(Double, Double)] = [(-1, 1), (2, 1), (.nan, 1), (0, .infinity)]
    for (start, end) in ranges {
        #expect(throws: WorkspaceError.invalidUtterance) {
            try workspace.append(Utterance(text: "无效片段", start: start, end: end, source: .microphone, speaker: .you))
        }
    }
    #expect(workspace.record.utterances.isEmpty)
}

@Test func anOlderMeetingWithoutAssistantSettingsStillOpens() throws {
    let raw: [String: Any] = [
        "id": UUID().uuidString,
        "title": "旧记录",
        "mode": "online",
        "phase": "review",
        "utterances": [],
        "revision": 2
    ]
    let record = try JSONDecoder().decode(MeetingRecord.self,
        from: JSONSerialization.data(withJSONObject: raw))
    #expect(record.recordingSettings == nil)

    let settings: [String: Any] = [
        "transcriptionModel": "fixture-whisper",
        "systemAudioEnabled": false,
        "speakerModelID": NSNull(),
        "expectedSpeakers": NSNull()
    ]
    let legacySettings = try JSONDecoder().decode(MeetingRecordingSettings.self,
        from: JSONSerialization.data(withJSONObject: settings))
    #expect(legacySettings.transcriptionProvider == "online")
    #expect(legacySettings.assistantProvider == nil)
    #expect(legacySettings.assistantModel == nil)
}
