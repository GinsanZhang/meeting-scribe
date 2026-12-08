import Foundation
import MeetingScribeCore

/// Explicit opt-in probe: synthetic text and tone only, no meeting records.
/// Reads a test key from the process environment without printing or persisting it.
@main struct OnlineServicesCheck {
    static func main() async {
        guard let key = ProcessInfo.processInfo.environment["MEETING_SCRIBE_TEST_SILICONFLOW_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            print("缺少环境变量 MEETING_SCRIBE_TEST_SILICONFLOW_KEY，未发送在线请求。")
            exit(EXIT_FAILURE)
        }
        var failed = false
        let settings = UserDefaults(suiteName: "com.meeting-scribe.app")
        let configured = settings?.string(forKey: "onlineTranscriptionModel") ?? ""
        let modelID = SiliconFlowSpeechRecognizer.supportedModels.contains(configured) ? configured : SiliconFlowSpeechRecognizer.modelID
        let recognizer = SiliconFlowSpeechRecognizer(apiKey: key, modelID: modelID)
        do {
            try await TranscriptionConnectionCheck.run(using: recognizer)
            print("在线转录：服务已响应（合成音，模型 \(modelID)）。")
        } catch {
            print("在线转录：未通过（\(error.localizedDescription)）。")
            failed = true
        }
        let model = settings?.string(forKey: "siliconFlowModel") ?? "Qwen/Qwen2.5-7B-Instruct"
        let configuration = AssistantServiceConfiguration(endpoint: .chatCompletions(URL(string: "https://api.siliconflow.cn/v1/chat/completions")!, apiKey: key), model: model)
        do {
            try await AssistantConnectionCheck.run(using: ChatAssistantModel(configuration: configuration))
            print("辅助模型：服务已返回结构化答案（模型 \(model)）。")
        } catch {
            print("辅助模型：未通过（\(error.localizedDescription)）。")
            failed = true
        }
        if failed { exit(EXIT_FAILURE) }
    }
}
