import Foundation
import AVFoundation
import CryptoKit
import MeetingScribeCore

/// Synthetic macOS speech only; verifies the fixture hash before uploading.
@main struct OnlineSpeechCheck {
    static func main() async {
        do { try await run() }
        catch { print("合成语音验证失败：\(error.localizedDescription)"); exit(EXIT_FAILURE) }
    }

    private static func run() async throws {
        guard let key = ProcessInfo.processInfo.environment["MEETING_SCRIBE_TEST_SILICONFLOW_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw ProbeError.missingKey
        }
        let url = URL(fileURLWithPath: "/private/tmp/meeting-scribe-speaker-check/tingting-a.caf")
        let digest = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        guard digest == "1f8656cb08718977733e728ad3d0216ca9ec49e619594f335e038533c7607f4e" else {
            throw ProbeError.fixtureMismatch
        }
        let root = URL(fileURLWithPath: "/private/tmp/meeting-scribe-online-speech").appendingPathComponent(UUID().uuidString)
        let archive = try MeetingArchive(directory: root)
        let recognizer = SiliconFlowSpeechRecognizer(apiKey: key)
        if CommandLine.arguments.contains("--retry") {
            let file = try AVAudioFile(forReading: url)
            guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw ArchiveError.invalidAudio }
            try file.read(into: buffer)
            guard let channel = buffer.floatChannelData?[0] else { throw ArchiveError.invalidAudio }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            var meeting = MeetingRecord(title: "合成补转录验证", mode: .online)
            meeting.phase = .review
            let gap = MeetingProcessingIssue(id: UUID(), kind: .transcription, source: .microphone,
                start: 0, end: Double(samples.count) / 16_000, message: "合成测试区间")
            meeting.processingIssues = [gap]
            try await archive.save(meeting)
            try await archive.appendAudio(samples, source: .microphone, at: 0, to: meeting.id)
            let result = try await archive.retryTranscription(issueID: gap.id, in: meeting.id, recognizer: recognizer)
            let text = result.utterances.map(\.text).joined()
            print("合成语音补转录：\(text)")
            guard result.processingIssues?.isEmpty == true,
                  ["验收", "测试", "客户"].allSatisfy({ text.contains($0) }) else { throw ProbeError.incomplete }
            print("补转录关键内容检查通过；仅代表这一段合成语音。")
            return
        }
        let session = RecordingSession(title: "合成语音验证", mode: .online,
            capture: SyntheticSpeechCapture(url: url), recognizer: recognizer, archive: archive)
        try await session.start()
        let result = await session.stop()
        let text = result.utterances.map(\.text).joined()
        print("合成语音转录：\(text)")
        print("发言片段：\(result.utterances.count)，未完成区间：\(result.processingIssues?.count ?? 0)。")
        guard result.processingIssues?.isEmpty != false,
              ["验收", "测试", "客户"].allSatisfy({ text.contains($0) }) else { throw ProbeError.incomplete }
        print("关键内容检查通过；仅代表这一段合成语音，不代表真实会议准确率。")
    }
}

private enum ProbeError: LocalizedError {
    case missingKey, fixtureMismatch, incomplete
    var errorDescription: String? {
        switch self {
        case .missingKey: "缺少环境变量 MEETING_SCRIBE_TEST_SILICONFLOW_KEY，未发送在线请求。"
        case .fixtureMismatch: "测试音频与预期合成样本不一致，未上传。"
        case .incomplete: "测试音频的关键内容未全部识别，或存在未完成区间。"
        }
    }
}

private actor SyntheticSpeechCapture: AudioCapturing {
    let url: URL
    init(url: URL) { self.url = url }
    func start(mode: MeetingScribeCore.MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        let file = try AVAudioFile(forReading: url)
        guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1 else { throw ArchiveError.invalidAudio }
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
