import Foundation
import Testing
@testable import MeetingScribeCore

private func sine(_ frequency: Double, amplitude: Float, count: Int) -> [Float] {
    (0..<count).map { Float(sin(Double($0) * 2 * .pi * frequency / 16_000)) * amplitude }
}

@Test func separationRequiresSpeechInBothTracks() {
    let low = sine(110, amplitude: 0.2, count: 16_000)
    let high = sine(220, amplitude: 0.2, count: 16_000)
    let mixture = zip(low, high).map { $0 + $1 }

    let overlap = SpeechSeparationAnalysis.overlap(in: [low, high], mixture: mixture)
    #expect(overlap != nil)
    let silent = [Float](repeating: 0, count: 16_000)
    #expect(SpeechSeparationAnalysis.overlap(in: [low, silent], mixture: low) == nil)
    #expect(SpeechSeparationAnalysis.overlap(in: [low, high], mixture: silent) == nil)
    #expect(SpeechSeparationAnalysis.overlap(in: [low], mixture: mixture) == nil)
}

@Test func separationOrdersTracksByPitchForStableLabels() throws {
    let high = sine(220, amplitude: 0.2, count: 16_000)
    let low = sine(110, amplitude: 0.2, count: 16_000)
    let mixture = zip(low, high).map { $0 + $1 }
    let overlap = try #require(SpeechSeparationAnalysis.overlap(in: [high, low], mixture: mixture))
    let lowerPitch = try #require(SpeechSeparationAnalysis.dominantPitch(overlap.lower))
    let higherPitch = try #require(SpeechSeparationAnalysis.dominantPitch(overlap.higher))
    #expect(abs(lowerPitch - 110) < 15)
    #expect(abs(higherPitch - 220) < 25)
}

private struct TwoTrackSeparator: SpeechSeparating {
    let maximumSamples = SpeechSeparationModelStore.maximumSamples
    let silentSecond: Bool
    let fails: Bool

    func separate(_ samples: [Float]) async throws -> [[Float]] {
        if fails { throw SpeechSeparationError.invalidModelOutput }
        let low = sine(110, amplitude: 0.15, count: samples.count)
        let high = silentSecond ? [Float](repeating: 0, count: samples.count) : sine(220, amplitude: 0.15, count: samples.count)
        return [low, high]
    }
}

private actor CountingRecognizer: SpeechRecognizing {
    let outputs: [[RecognizedSpeech]]
    private(set) var calls = 0
    private(set) var lengths: [Int] = []
    init(_ outputs: [[RecognizedSpeech]]) { self.outputs = outputs }
    func prepare() async throws {}
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        calls += 1
        lengths.append(samples.count)
        return calls <= outputs.count ? outputs[calls - 1] : []
    }
}

@Test func overlappingVoicesAreTranscribedSeparatelyWithProvisionalSpeakers() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let recognizer = CountingRecognizer([
        [RecognizedSpeech(text: "低音这条线", start: 0, end: 2)],
        [RecognizedSpeech(text: "高音这条线", start: 0, end: 3)]
    ])
    let session = RecordingSession(title: "重叠分离", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 32_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: try MeetingArchive(directory: root),
        speechSeparator: TwoTrackSeparator(silentSecond: false, fails: false))
    try await session.start()
    let record = await session.stop()
    #expect(record.utterances.count == 2)
    #expect(record.utterances.map(\.text) == ["低音这条线", "高音这条线"])
    #expect(record.utterances.map(\.speaker.name) == ["说话人 1", "说话人 2"])
    #expect(record.utterances.map(\.speaker.id) == ["separated-1", "separated-2"])
    #expect(await recognizer.calls == 2)
}

@Test func separationWithOnlyOneActiveVoiceKeepsTheMixtureTranscript() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let recognizer = CountingRecognizer([[RecognizedSpeech(text: "只有一个人说话", start: 0, end: 3)]])
    let session = RecordingSession(title: "单人回退", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 32_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: try MeetingArchive(directory: root),
        speechSeparator: TwoTrackSeparator(silentSecond: true, fails: false))
    try await session.start()
    let record = await session.stop()
    #expect(await recognizer.calls == 1)
    #expect(record.utterances.count == 1)
    #expect(record.utterances[0].text == "只有一个人说话")
    #expect(record.utterances[0].speaker == .unknown)
    #expect(record.processingIssues?.isEmpty ?? true)
}

@Test func separationFailureFallsBackToMixtureWithoutSurfacingIssues() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let recognizer = CountingRecognizer([[RecognizedSpeech(text: "分离失败仍转录", start: 0, end: 3)]])
    let session = RecordingSession(title: "分离失败回退", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 32_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: try MeetingArchive(directory: root),
        speechSeparator: TwoTrackSeparator(silentSecond: false, fails: true))
    try await session.start()
    let record = await session.stop()
    #expect(await recognizer.calls == 1)
    #expect(record.utterances.map(\.text) == ["分离失败仍转录"])
    #expect(record.processingIssues?.isEmpty ?? true)
}

@Test func separationPadsWindowsToTheModelWindowAndAppliesGlossary() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let recognizer = CountingRecognizer([
        [RecognizedSpeech(text: "低音说下总同意", start: 0, end: 2)],
        [RecognizedSpeech(text: "高音说可以", start: 0, end: 2)]
    ])
    let session = RecordingSession(title: "八秒窗", mode: .inPerson,
        capture: FixtureCapture(packets: [AudioPacket(samples: [Float](repeating: 0.2, count: 32_000), source: .microphone, start: 0)]),
        recognizer: recognizer, archive: try MeetingArchive(directory: root),
        glossary: TranscriptionGlossary(entries: ["夏总=下总"]),
        speechSeparator: TwoTrackSeparator(silentSecond: false, fails: false))
    try await session.start()
    let record = await session.stop()
    #expect(await recognizer.lengths.allSatisfy { $0 == SpeechSeparationModelStore.maximumSamples })
    #expect(record.utterances.contains { $0.text == "低音说夏总同意" })
}
