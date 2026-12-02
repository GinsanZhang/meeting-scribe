import Foundation
import AVFoundation
import MeetingScribeCore
import Darwin

/// Real pinned SpeakerKit inference on explicit synthetic fixtures only.
@main struct SpeakerCheck {
    static func main() async {
        do { try await run() }
        catch { print("Speaker check failed:", error.localizedDescription); exit(1) }
    }

    static func run() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/meeting-scribe-speaker-check")
        let run = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        let arguments = Array(CommandLine.arguments.dropFirst())
        let names = arguments.isEmpty ? ["tingting-a", "tingting-b", "meijia-a"] : arguments
        guard names.count == 3, names.allSatisfy({ !$0.contains("/") && !$0.contains("..") }) else { throw ArchiveError.invalidAudio }
        let expectedSpeakers = ProcessInfo.processInfo.environment["MEETING_SCRIBE_EXPECTED_SPEAKERS"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        var clips: [[Float]] = []
        for name in names { clips.append(try read(root.appendingPathComponent(name + ".caf"))) }
        let diarizer = SpeakerKitDiarizer(expectedSpeakers: expectedSpeakers, downloadBase: root.appendingPathComponent("models"))
        let started = Date()
        try await diarizer.prepare()
        let prepared = Date()
        print("Pinned speaker model prepared in", prepared.timeIntervalSince(started), "seconds"); fflush(stdout)
        var observations: [VoiceObservation] = []
        var metrics: [[String: Any]] = []
        for (index, clip) in clips.enumerated() {
            let before = Date()
            let observation = try await diarizer.voiceObservation(clip)
            observations.append(observation)
            metrics.append(["fixture": names[index], "audioSeconds": Double(clip.count) / 16_000,
                "speechSeconds": observation.duration, "rms": observation.rms, "clippedFraction": observation.clippedFraction,
                "embeddingDimensions": observation.embedding.count, "processingSeconds": Date().timeIntervalSince(before)])
            print("Analyzed", names[index]); fflush(stdout)
        }
        let same = similarity(observations[0].embedding, observations[1].embedding)
        let different = similarity(observations[0].embedding, observations[2].embedding)
        let directory = try SpeakerDirectory(directory: run.appendingPathComponent("Speakers"))
        let contact = try await directory.createContact(name: "合成测试声线 " + names[0])
        let reference = try await directory.rememberVoice(for: contact.id, observation: observations[0])
        let reopened = try SpeakerDirectory(directory: run.appendingPathComponent("Speakers"))
        let sameCandidate = await reopened.matchVoice(observations[1])
        let differentCandidate = await reopened.matchVoice(observations[2])
        try await reopened.forgetVoice(reference.id)
        let forgottenCandidate = await reopened.matchVoice(observations[1])

        let gap = [Float](repeating: 0, count: 8_000)
        let mixed = clips[0] + gap + clips[2] + gap + clips[1]
        let firstEnd = Double(clips[0].count) / 16_000
        let secondStart = firstEnd + 0.5
        let secondEnd = secondStart + Double(clips[2].count) / 16_000
        let thirdStart = secondEnd + 0.5
        let mixedBefore = Date()
        let activities = try await diarizer.analyze(mixed)
        func dominant(_ start: Double, _ end: Double) -> Int? {
            var durations: [Int: Double] = [:]
            for item in activities {
                durations[item.localID, default: 0] += max(0, min(end, item.end) - max(start, item.start))
            }
            return durations.max { $0.value < $1.value }.flatMap { $0.value >= (end - start) * 0.5 ? $0.key : nil }
        }
        let first = dominant(0, firstEnd)
        let second = dominant(secondStart, secondEnd)
        let third = dominant(thirdStart, Double(mixed.count) / 16_000)
        var failures: [String] = []
        if sameCandidate?.contact.id != contact.id || sameCandidate?.requiresConfirmation != true { failures.append("同声线新内容未给出待确认候选") }
        if differentCandidate != nil { failures.append("不同声线被错误推荐为同一联系人") }
        if forgottenCandidate != nil { failures.append("删除声纹后仍被匹配") }
        if first == nil || second == nil || third == nil || first != third || first == second { failures.append("合成轮流发言的两名说话人未稳定区分") }
        let result: [String: Any] = [
            "modelID": SpeakerKitDiarizer.voiceModelID, "expectedSpeakers": expectedSpeakers as Any, "source": "macOS synthetic speech only; no microphone",
            "modelPreparationSeconds": prepared.timeIntervalSince(started), "clips": metrics,
            "sameVoiceCosine": same, "differentVoiceCosine": different,
            "sameVoiceCandidate": sameCandidate != nil, "differentVoiceCandidate": differentCandidate != nil,
            "mixedAudioSeconds": Double(mixed.count) / 16_000, "mixedProcessingSeconds": Date().timeIntervalSince(mixedBefore),
            "dominantSpeakerIDs": [first ?? -1, second ?? -1, third ?? -1],
            "activities": activities.map { ["speaker": $0.localID, "start": $0.start, "end": $0.end] as [String: Any] },
            "failures": failures
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: run.appendingPathComponent("report.json"), options: .atomic)
        print("Same/different cosine:", same, different)
        print("Dominant speaker IDs:", first ?? -1, second ?? -1, third ?? -1)
        print("Checks:", failures.isEmpty ? "passed limited synthetic checks; human-voice calibration still required" : failures.joined(separator: "; "))
        print("Report:", run.path)
        if !failures.isEmpty { exit(1) }
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard file.length >= 48_000, file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw ArchiveError.invalidAudio }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw ArchiveError.invalidAudio }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return -1 }
        let numerator = zip(a, b).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
        let scale = sqrt(a.reduce(0.0) { $0 + Double($1) * Double($1) } * b.reduce(0.0) { $0 + Double($1) * Double($1) })
        return scale > 0 ? numerator / scale : -1
    }
}
