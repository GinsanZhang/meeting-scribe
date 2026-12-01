import Foundation
import AVFoundation
import MeetingScribeCore
import Darwin

/// Real local inference on an explicitly supplied fixture, with no microphone access.
@main struct SpeechBenchmark {
    static func main() async {
        do { try await run() }
        catch { print("Speech benchmark failed:", error.localizedDescription); exit(1) }
    }

    private static func run() async throws {
        guard CommandLine.arguments.count >= 2 else {
            print("Usage: benchmark <16 kHz mono audio fixture> [Whisper model]")
            return
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let arguments = Array(CommandLine.arguments.dropFirst()).filter { $0 != "--require-chinese" }
        let model = arguments.count > 1 ? arguments[1] : "openai_whisper-base"
        let root = URL(fileURLWithPath: "/private/tmp/meeting-scribe-speech-benchmark")
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1 else { throw ArchiveError.invalidAudio }
        let duration = Double(file.length) / 16_000
        let run = root.appendingPathComponent(UUID().uuidString)
        let archive = try MeetingArchive(directory: run)
        let recognizer = WhisperKitEngine(model: model, downloadBase: root.appendingPathComponent("models"))
        let before = Date()
        try await recognizer.prepare()
        let prepared = Date()
        let session = RecordingSession(title: "真实模型验收 · 合成语音", mode: .online,
                                       capture: FileFixtureCapture(url: url), recognizer: recognizer, archive: archive)
        try await session.start()
        let result = await session.stop()
        let completed = Date()
        let output = result.utterances.map { "[\($0.start)-\($0.end)] \($0.text)" }.joined(separator: "\n")
        let text = result.utterances.map(\.text).joined()
        let qualityIssue: String? = text.contains("<|") ? "转录包含模型控制标记"
            : CommandLine.arguments.contains("--require-chinese") && !text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) ? "中文语音未输出中文转录" : nil
        let report = """
        Model: \(model)
        Physical memory bytes: \(ProcessInfo.processInfo.physicalMemory)
        Fixture: \(url.lastPathComponent) (synthetic speech; no microphone)
        Audio seconds: \(duration)
        Model preparation seconds: \(prepared.timeIntervalSince(before))
        Pipeline processing seconds: \(completed.timeIntervalSince(prepared))
        Error: \(await session.errorMessage ?? "none")
        Quality check: \(qualityIssue ?? "passed (limited fixture checks; not full accuracy acceptance)")
        Transcript:
        \(output)
        """
        try report.write(to: run.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report)
        print("Saved benchmark:", run.path)
        if let qualityIssue { throw BenchmarkQualityFailure(message: qualityIssue) }
    }
}

private struct BenchmarkQualityFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private actor FileFixtureCapture: AudioCapturing {
    let url: URL
    init(url: URL) { self.url = url }
    func start(mode: MeetingScribeCore.MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        let file = try AVAudioFile(forReading: url)
        let (stream, continuation) = AsyncThrowingStream<AudioPacket, Error>.makeStream()
        var frame: AVAudioFramePosition = 0
        while frame < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000) else { throw ArchiveError.invalidAudio }
            try file.read(into: buffer)
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { break }
            let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
            continuation.yield(AudioPacket(samples: samples, source: .microphone, start: Double(frame) / 16_000))
            frame += AVAudioFramePosition(buffer.frameLength)
        }
        continuation.finish()
        return stream
    }
    func stop() async {}
}
