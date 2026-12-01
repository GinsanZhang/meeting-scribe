import Foundation
import MeetingScribeCore

/// Labelled synthetic text only. No device, model service, user settings or keys.
@main struct ContextFixture {
    static func main() async throws {
        let archive = try MeetingArchive(directory: URL(fileURLWithPath: "/private/tmp/meeting-scribe-qa-data/Meetings"))
        let id = UUID(uuidString: "A6E4C7D1-8B34-41E0-A9C6-273A5E4F0912")!
        if (try? await archive.load(id)) != nil {
            print("Synthetic context fixture already exists; kept its saved edits.")
            return
        }
        var meeting = MeetingRecord(id: id, title: "长会上下文验证 · 合成文字 · 无录音", mode: .online)
        meeting.startedAt = Date().addingTimeInterval(-1_200)
        meeting.endedAt = Date()
        meeting.phase = .review
        for index in 0..<40 {
            let text = index == 0 ? "BLUE_SENTINEL_471 的交付期限是周二上午。这是合成测试信息。" : "合成议题\(index)：以下为模拟的背景说明，不是真实会议。"
            meeting.utterances.append(Utterance(text: text, start: Double(index * 30), end: Double(index * 30 + 20), source: .system,
                speaker: SpeakerIdentity(id: "qa-context-speaker", name: "合成参会者")))
        }
        let assistant = MeetingAssistant(model: FixtureMinutes())
        await assistant.observe(meeting)
        if let note = await assistant.snapshot().notes.first { try await assistant.confirmNote(note.id) }
        try await archive.save(meeting)
        try await archive.saveAssistant(await assistant.snapshot(), for: meeting.id)
        print("Created labelled synthetic context fixture:", meeting.id)
    }
}

private struct FixtureMinutes: AssistantGenerating {
    func generate(_ context: AssistantContext) async throws -> AssistantOutput {
        var notes: [NoteProposal] = []
        for (index, speech) in context.meeting.utterances.enumerated() {
            for detail in 0..<8 {
                let target = index == 0 && detail == 0
                let text = target ? "BLUE_SENTINEL_471 的交付期限是周二上午。" : "合成纪要\(index)-\(detail)：" + String(repeating: "这里保留用于界面验证的背景细节。", count: 10)
                notes.append(NoteProposal(kind: target ? .action : .topic, text: text, utteranceIDs: [speech.id], due: target ? "周二上午" : nil))
            }
        }
        return AssistantOutput(notes: notes)
    }
}
