import Foundation
import MeetingScribeCore
import Darwin

/// Explicit synthetic meeting fixtures only; the check always uses the configured
/// online service and never starts or contacts a local model server.
@main struct AssistantCheck {
    static func main() async {
        do { try await run() }
        catch { print("Assistant check failed:", error.localizedDescription); exit(1) }
    }

    static func run() async throws {
        let settings = UserDefaults(suiteName: "com.meeting-scribe.app")
        let modelOverride = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") }
        let modelName = modelOverride ?? (settings?.string(forKey: "siliconFlowModel") ?? "Qwen/Qwen2.5-7B-Instruct")
        let root = URL(fileURLWithPath: "/private/tmp/meeting-scribe-assistant-check").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let transport = SyntheticFixtureTransport(directory: root)
        let endpoint: AssistantEndpoint
        guard let key = ProcessInfo.processInfo.environment["MEETING_SCRIBE_TEST_SILICONFLOW_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw OnlineProbeError.missingKey
        }
        endpoint = .chatCompletions(URL(string: "https://api.siliconflow.cn/v1/chat/completions")!, apiKey: key)
        let model = ChatAssistantModel(configuration: AssistantServiceConfiguration(endpoint: endpoint, model: modelName), transport: transport)
        let library = try KnowledgeLibrary(directory: root.appendingPathComponent("knowledge"))
        var meeting = MeetingRecord(title: "合成验收 · 交付安排", mode: .online)
        let owner = Utterance(text: "我负责测试，十二月三日提交测试结果。", start: 0, end: 3, source: .microphone, speaker: .you)
        let condition = Utterance(text: "目前提议十二月七日上线，但要先得到客户确认，今天还不能定。", start: 3, end: 8, source: .system, speaker: .remote)
        let question = Utterance(text: "按照验收条款，十二月四日能验收吗？", start: 8, end: 11, source: .system, speaker: .remote)
        meeting.utterances = [owner, condition, question]
        let documentFile = root.appendingPathComponent("验收条款.txt")
        try "验收条款：测试通过并取得客户书面确认后才可验收。该条款未规定验收日，也未规定额外收费。".write(to: documentFile, atomically: true, encoding: .utf8)
        let document = try await library.importFile(documentFile)
        let assistant = MeetingAssistant(model: model, knowledgeLibrary: library)
        await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id]))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var failures: [String] = []

        let automaticStarted = Date()
        await transport.setPhase("autonomous")
        await assistant.observe(meeting)
        let automatic = await assistant.snapshot()
        try encoder.encode(automatic).write(to: root.appendingPathComponent("01-autonomous.json"), options: .atomic)
        if automatic.issue != nil || automatic.notes.isEmpty { failures.append("自动纪要未成功生成") }
        if !automatic.notes.contains(where: { $0.kind == .action && $0.ownerUtteranceID == owner.id && $0.due == "十二月三日" }) {
            failures.append("未保留明确待办的负责人和期限")
        }
        if !automatic.assistance.contains(where: { $0.kind == .question && $0.utteranceIDs.contains(question.id) }) { failures.append("未识别现场明确问题") }
        if !automatic.assistance.contains(where: { $0.kind == .question && $0.utteranceIDs.contains(question.id) && $0.text.contains("测试") && $0.text.contains("确认") && $0.status == .insufficientEvidence }) {
            failures.append("现场问题未给出验收前提及依据不足状态")
        }
        print("Autonomous seconds:", Date().timeIntervalSince(automaticStarted)); fflush(stdout)

        let knownStarted = Date()
        await transport.setPhase("grounded-question")
        await assistant.ask("按照验收条款，十二月四日能验收吗？请说明前提。", in: meeting, selectedUtteranceID: question.id)
        let known = await assistant.snapshot()
        try encoder.encode(known).write(to: root.appendingPathComponent("02-grounded-question.json"), options: .atomic)
        if let answer = known.conversation.last {
            if answer.status == .failed || answer.knowledge.isEmpty || !answer.text.contains("确认") { failures.append("有资料问题缺少条款引用或确认条件") }
            if answer.status != .insufficientEvidence { failures.append("验收前提尚未确认，却未标记依据不足") }
            if !answer.text.contains("三") && !answer.text.contains("3") { failures.append("验收回答遗漏已经明确的测试结果提交日期") }
        } else { failures.append("有资料问题无回答") }
        print("Grounded question seconds:", Date().timeIntervalSince(knownStarted)); fflush(stdout)

        await transport.setPhase("missing-evidence")
        await assistant.ask("额外收费金额是多少？", in: meeting)
        let missing = await assistant.snapshot()
        try encoder.encode(missing).write(to: root.appendingPathComponent("03-missing-evidence.json"), options: .atomic)
        if missing.conversation.last?.status != .insufficientEvidence { failures.append("缺少金额依据的问答未返回依据不足状态") }
        if let answer = missing.conversation.last,
           !["金额", "报价", "费用", "收费", "成本", "价格", "amount", "fee", "cost", "price"].contains(where: { answer.text.localizedCaseInsensitiveContains($0) }) {
            failures.append("金额问题的回答偏离了当前问题")
        }
        print("Missing evidence completed"); fflush(stdout)

        let conflictFile = root.appendingPathComponent("补充验收条款.txt")
        try "补充验收条款：不需要客户书面确认，只要测试通过就可验收。此文件未注明签署日期或优先级。".write(to: conflictFile, atomically: true, encoding: .utf8)
        let conflict = try await library.importFile(conflictFile)
        await assistant.setKnowledgeScope(KnowledgeScope(documentIDs: [document.id, conflict.id]))
        await transport.setPhase("conflicting-evidence")
        await assistant.ask("两份验收条款对于客户书面确认的要求是否一致？现在应按哪份执行？", in: meeting)
        let conflicting = await assistant.snapshot()
        try encoder.encode(conflicting).write(to: root.appendingPathComponent("04-conflicting-evidence.json"), options: .atomic)
        if let answer = conflicting.conversation.last {
            if Set(answer.knowledge.map(\.documentID)) != Set([document.id, conflict.id]) || !(answer.text.contains("冲突") || answer.text.contains("不一致") || answer.text.contains("不同") || answer.text.contains("矛盾")) {
                failures.append("冲突回答未同时呈现两份依据及差异")
            }
            if answer.status != .insufficientEvidence { failures.append("资料优先级未明确，冲突问题仍被标为确定答案") }
        } else { failures.append("冲突问题无回答") }
        let report = """
        Model: \(modelName)
        Endpoint: SiliconFlow online (synthetic content only)
        Sources: synthetic meeting and synthetic TXT only; no microphone or application data
        Checks: \(failures.isEmpty ? "passed limited fixture checks; manual review still required" : failures.joined(separator: "; "))
        Results: \(root.path)
        """
        try report.write(to: root.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report)
        if !failures.isEmpty { exit(1) }
    }
}

private enum OnlineProbeError: LocalizedError {
    case missingKey
    var errorDescription: String? { "缺少环境变量 MEETING_SCRIBE_TEST_SILICONFLOW_KEY，未发送在线请求。" }
}

private actor SyntheticFixtureTransport: AssistantHTTPTransport {
    let directory: URL
    var sequence = 0
    var phase = "autonomous"
    init(directory: URL) { self.directory = directory }
    func setPhase(_ phase: String) { self.phase = phase }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sequence += 1
        let prefix = String(format: "%02d", sequence) + "-" + phase
        try request.httpBody?.write(to: directory.appendingPathComponent(prefix + "-request.json"), options: .atomic)
        let result = try await URLSessionAssistantTransport().send(request)
        try result.0.write(to: directory.appendingPathComponent(prefix + "-response.json"), options: .atomic)
        return result
    }
}
