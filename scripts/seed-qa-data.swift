import Foundation
import MeetingScribeCore

/// Deterministic, visibly labelled interaction data for the isolated QA app only.
@main struct SeedQA {
    static func main() async throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MEETING_SCRIBE_QA_DATA_ROOT"] ?? "/private/tmp/meeting-scribe-qa-data")
        let archive = try MeetingArchive(directory: root.appendingPathComponent("Meetings"))
        let library = try KnowledgeLibrary(directory: root.appendingPathComponent("Knowledge"))
        let id = UUID(uuidString: "5F5B7D79-DC2B-4BCA-80C9-87DAB53E51A4")!
        let recoveryID = UUID(uuidString: "A4A0A6F1-68CF-4A70-9B5E-1EBB96A46D6D")!
        let cleanedID = UUID(uuidString: "D2B8A0AF-4D25-4D02-9F7B-1DF9C5EACB78")!
        let expiredID = UUID(uuidString: "F3CF7F67-00B3-4C7B-BF5A-3BF3F33DAE9B")!
        if CommandLine.arguments.contains("--add-retry-fixture") {
            let retryID = UUID(uuidString: "8B9D19C5-C7D2-4B1D-97A9-72AF41C5823A")!
            if try await archive.list().records.contains(where: { $0.id == retryID }) {
                print("Retry fixture already exists; preserved edits.")
                return
            }
            var meeting = MeetingRecord(id: retryID, title: "隔离测试 · 补转录", mode: .online)
            meeting.startedAt = Date().addingTimeInterval(-8)
            meeting.phase = .recording
            meeting.utterances = [Utterance(text: "合成测试文字", start: 0, end: 4, source: .microphone, speaker: .you)]
            try await archive.save(meeting)
            let samples = (0..<128_000).map { Float(sin(Double($0) * 2 * .pi * 330 / 16_000) * 0.03) }
            try await archive.appendAudio(samples, source: .microphone, at: 0, to: retryID)
            _ = try await archive.recover(retryID)
            print("Added a recovered synthetic meeting with a retryable audio gap.")
            return
        }
        if CommandLine.arguments.contains("--add-long-transcript-fixture") {
            let longID = UUID(uuidString: "D971A72A-0B9A-4C2C-BB57-F0EE35A2C812")!
            if try await archive.list().records.contains(where: { $0.id == longID }) {
                print("Long-transcript fixture already exists; preserved edits.")
                return
            }
            var meeting = MeetingRecord(id: longID, title: "隔离测试 · 400段会议与波形", mode: .online)
            meeting.startedAt = Date().addingTimeInterval(-900)
            meeting.endedAt = Date()
            meeting.phase = .archived
            meeting.utterances = (0..<400).map { index in
                Utterance(text: "这是第 \(index + 1) 段合成会议文字，用于检查长会议中的界面响应。", start: Double(index * 5), end: Double(index * 5 + 4), source: .microphone, speaker: .you)
            }
            try await archive.save(meeting)
            let samples = (0..<(400 * 5 * 16_000)).map { Float(sin(Double($0) * 2 * .pi * 330 / 16_000) * 0.03) }
            try await archive.appendAudio(samples, source: .microphone, at: 0, to: longID)
            let output = AssistantOutput(notes: (0..<9).map { index in
                NoteProposal(kind: .topic, text: "合成纪要 \(index + 1)", utteranceIDs: [meeting.utterances[index].id])
            }, assistance: (0..<10).map { index in
                AssistanceProposal(kind: .reminder, question: "合成提醒 \(index + 1)", text: "这是用于界面测试的建议内容。", status: .ready, utteranceIDs: [meeting.utterances[index].id])
            })
            let assistant = MeetingAssistant(model: FixtureModel(output: output), knowledgeLibrary: library)
            await assistant.observe(meeting)
            try await archive.saveAssistant(await assistant.snapshot(), for: longID)
            print("Added a synthetic 400-segment meeting with audio and assistant cards.")
            return
        }
        if CommandLine.arguments.contains("--add-expired-audio-fixture") {
            if try await archive.list().records.contains(where: { $0.id == expiredID }) {
                print("Expired-audio QA fixture already exists; preserved edits.")
                return
            }
            let now = Date()
            var expired = MeetingRecord(id: expiredID, title: "隔离到期 · 自动清理", mode: .online)
            expired.startedAt = now.addingTimeInterval(-31 * 24 * 60 * 60)
            expired.endedAt = now.addingTimeInterval(-30 * 24 * 60 * 60)
            expired.phase = .archived
            expired.failureMessage = "隔离到期数据：用于验证归档后保留周期。"
            expired.utterances = [Utterance(text: "超过保留周期的录音仍保留文字。", start: 0, end: 4, source: .microphone, speaker: SpeakerIdentity(id: "expired-speaker", name: "说话人 1"))]
            try await archive.save(expired)
            let samples = (0..<64_000).map { Float(sin(Double($0) * 2 * .pi * 330 / 16_000) * 0.03) }
            try await archive.appendAudio(samples, source: .microphone, at: 0, to: expiredID)
            try await archive.setRetentionPolicy(.days(7))
            print("Added an expired-audio fixture and set isolated retention to 7 days.")
            return
        }
        if CommandLine.arguments.contains("--add-cleaned-audio-fixture") {
            if try await archive.list().records.contains(where: { $0.id == cleanedID }) {
                print("Cleaned-audio QA fixture already exists; preserved edits.")
                return
            }
            var cleaned = MeetingRecord(id: cleanedID, title: "隔离清理 · 文字保留", mode: .online)
            cleaned.startedAt = Date().addingTimeInterval(-45)
            cleaned.endedAt = Date().addingTimeInterval(-30)
            cleaned.phase = .archived
            cleaned.failureMessage = "隔离清理数据：录音已按规则移除；文字和纪要仍保留。"
            cleaned.utterances = [Utterance(text: "这段文字在录音清理后仍可查看。", start: 0, end: 4, source: .microphone, speaker: SpeakerIdentity(id: "cleaned-speaker", name: "说话人 1"))]
            try await archive.save(cleaned)
            let samples = (0..<64_000).map { Float(sin(Double($0) * 2 * .pi * 330 / 16_000) * 0.03) }
            try await archive.appendAudio(samples, source: .microphone, at: 0, to: cleanedID)
            try await archive.removeAudio(cleanedID, at: Date())
            print("Added a cleaned-audio fixture to the isolated QA archive.")
            return
        }
        if CommandLine.arguments.contains("--add-recovery-fixture") {
            if try await archive.list().records.contains(where: { $0.id == recoveryID }) {
                print("Recovery QA fixture already exists; preserved edits.")
                return
            }
            var recovery = MeetingRecord(id: recoveryID, title: "隔离恢复 · 未完成会议", mode: .online)
            recovery.startedAt = Date().addingTimeInterval(-20)
            recovery.phase = .recording
            recovery.failureMessage = "隔离恢复数据：会议在收尾前中断；不代表真实录音故障。"
            let speaker = SpeakerIdentity(id: "recovery-speaker", name: "说话人 1")
            recovery.utterances = [Utterance(text: "这段内容应该可以恢复。", start: 0, end: 4, source: .microphone, speaker: speaker)]
            try await archive.save(recovery)
            let samples = (0..<64_000).map { Float(sin(Double($0) * 2 * .pi * 330 / 16_000) * 0.03) }
            try await archive.appendAudio(samples, source: .microphone, at: 0, to: recoveryID)
            print("Added an interrupted recovery fixture to the isolated QA archive.")
            return
        }
        if try await archive.list().records.contains(where: { $0.id == id }) {
            if CommandLine.arguments.contains("--restore-explicit-scope") {
                var state = try await archive.loadAssistant(for: id)
                state.knowledgeScope.projectIDs = []
                state.revision += 1
                try await archive.saveAssistant(state, for: id)
                print("Restored the fixture's original document-only scope; preserved note edits.")
                return
            }
            if CommandLine.arguments.contains("--add-manual-exchange") {
                let meeting = try await archive.load(id)
                let state = try await archive.loadAssistant(for: id)
                guard state.conversation.isEmpty, let selected = meeting.utterances.dropFirst().first else {
                    print("QA fixture already has a manual exchange, or has no selectable speech.")
                    return
                }
                let passage = state.assistance.first?.knowledge.first
                let answer = AnswerProposal(
                    text: "资料记录 12 月 4 日验收、12 月 7 日上线；是否提前发布仍需确认测试结果和客户条件。",
                    utteranceIDs: [selected.id],
                    status: .ready,
                    passageIDs: passage.map { [$0.id] } ?? []
                )
                let assistant = MeetingAssistant(
                    model: FixtureModel(output: AssistantOutput(answer: answer)),
                    knowledgeLibrary: library,
                    initialState: state,
                    initialMeeting: meeting
                )
                await assistant.ask("交付日期与之前安排有什么差异？", in: meeting, selectedUtteranceID: selected.id)
                try await archive.saveAssistant(await assistant.snapshot(), for: id)
                print("Added a cited manual exchange to the isolated QA fixture.")
                return
            }
            print("QA fixture already exists; preserved edits.")
            return
        }
        let project = try await library.createProject(name: "交互测试项目")
        let file = root.appendingPathComponent("演示交付安排.md")
        try "# 交付安排\n\n约定 12 月 4 日验收、12 月 7 日上线。测试结果在验收前确认。".write(to: file, atomically: true, encoding: .utf8)
        let doc = try await library.importFile(file, projectID: project.id)
        var meeting = MeetingRecord(id: id, title: "交互验证 · 合成测试音", mode: .inPerson)
        meeting.startedAt = Date()
        meeting.endedAt = meeting.startedAt?.addingTimeInterval(16)
        meeting.phase = .archived
        meeting.projectID = project.id
        meeting.failureMessage = "交互验证数据：文字与纪要为预设示例，语音为合成测试音；不代表真实转录或模型输出。"
        let first = SpeakerIdentity(id: "speaker-1", name: "说话人 1")
        let second = SpeakerIdentity(id: "speaker-2", name: "说话人 2")
        meeting.utterances = [
            Utterance(text: "安排是 12 月 4 日验收、12 月 7 日上线。", start: 0, end: 4, source: .microphone, speaker: first),
            Utterance(text: "测试还需两天，12 月 4 日能发布吗？", start: 4, end: 8, source: .microphone, speaker: second),
            Utterance(text: "需要再与客户确认，先不要改发布日期。", start: 8, end: 12, source: .microphone, speaker: first),
            Utterance(text: "我会在 12 月 3 日提供测试结果。", start: 12, end: 16, source: .microphone, speaker: second)
        ]
        try await archive.save(meeting)
        let samples = (0..<256_000).map { Float(sin(Double($0) * 2 * .pi * 330 / 16_000) * 0.03) }
        try await archive.appendAudio(samples, source: .microphone, at: 0, to: id)
        let speech = meeting.utterances
        let output = AssistantOutput(notes: [
            NoteProposal(kind: .topic, text: "核对验收、发布与测试条件", utteranceIDs: [speech[0].id, speech[1].id]),
            NoteProposal(kind: .decision, text: "目前保留原发布日期，提前发布尚未决定", utteranceIDs: [speech[2].id]),
            NoteProposal(kind: .action, text: "提供测试结果", utteranceIDs: [speech[3].id], ownerUtteranceID: speech[3].id, due: "12 月 3 日"),
            NoteProposal(kind: .openQuestion, text: "是否提前发布仍需客户确认", utteranceIDs: [speech[1].id, speech[2].id])
        ], assistance: [
            AssistanceProposal(kind: .question, question: "12 月 4 日能发布吗？", text: "资料约定 12 月 4 日验收、12 月 7 日上线。提前发布尚无共识，还需要确认测试和客户条件。", status: .ready, utteranceIDs: [speech[0].id, speech[1].id, speech[2].id], passageIDs: doc.passages.map(\.id)),
            AssistanceProposal(kind: .followUp, question: "测试结果能否满足验收条件？", text: "可以追问测试结果的验收标准和客户确认安排。", status: .ready, utteranceIDs: [speech[2].id, speech[3].id], priority: .important)
        ])
        let assistant = MeetingAssistant(model: FixtureModel(output: output), knowledgeLibrary: library)
        await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [doc.id]))
        await assistant.observe(meeting)
        if let note = await assistant.snapshot().notes.first(where: { $0.kind == .action }) {
            try await assistant.editNote(note.id, text: "整理测试结果，补充验收风险说明")
            await assistant.observe(meeting)
        }
        try await archive.saveAssistant(await assistant.snapshot(), for: id)
        _ = try await SpeakerDirectory(directory: root.appendingPathComponent("Speakers")).createContact(name: "陈宇（测试联系人）")
        print("Seeded isolated QA data with explicit synthetic labels.")
    }
}

private struct FixtureModel: AssistantGenerating {
    let output: AssistantOutput
    func generate(_ context: AssistantContext) async throws -> AssistantOutput { output }
}
