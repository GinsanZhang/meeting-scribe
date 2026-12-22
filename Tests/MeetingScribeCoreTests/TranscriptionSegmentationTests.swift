import Foundation
import Testing
import MeetingScribeCore

private func speech(_ seconds: Double, level: Float = 0.2) -> [Float] {
    [Float](repeating: level, count: Int(seconds * 16_000))
}

private func silence(_ seconds: Double, level: Float = 0) -> [Float] {
    [Float](repeating: level, count: Int(seconds * 16_000))
}

private func windows(of segmenter: inout SilenceEndpointSegmenter, appending samples: [Float], atFrame frame: Int = 0) -> [Range<Int>] {
    var output = segmenter.append(samples, atFrame: frame)
    if let tail = segmenter.finish() { output.append(tail) }
    return output
}

@Test func aPauseAfterTheMinimumDurationClosesTheWindowInTheSilence() {
    var segmenter = SilenceEndpointSegmenter()
    let samples = speech(5) + silence(2) + speech(5)
    let result = windows(of: &segmenter, appending: samples)
    #expect(result == [0..<82_800, 82_800..<192_000])
}

@Test func pausesShorterThanTheMinimumDurationStayInsideOneWindow() {
    var segmenter = SilenceEndpointSegmenter()
    let samples = speech(3) + silence(1) + speech(3) + silence(1) + speech(3)
    let result = windows(of: &segmenter, appending: samples)
    #expect(result == [0..<114_800, 114_800..<176_000])
}

@Test func continuousSpeechIsCutBeforeTheMaximumWindow() {
    var segmenter = SilenceEndpointSegmenter()
    let samples = speech(40)
    let result = windows(of: &segmenter, appending: samples)
    #expect(result.count == 3)
    #expect(result.allSatisfy { $0.count >= 80_000 && $0.count <= 240_000 })
    #expect(result.map(\.count).reduce(0, +) == samples.count)
    #expect(result.first?.lowerBound == 0)
    #expect(result.last?.upperBound == samples.count)
    #expect(result[1].lowerBound == result[0].upperBound)
    #expect(result[2].lowerBound == result[1].upperBound)
}

@Test func longSilenceProducesNoWindows() {
    var segmenter = SilenceEndpointSegmenter()
    let result = windows(of: &segmenter, appending: silence(30))
    #expect(result.isEmpty)
}

@Test func aShortTrailingUtteranceIsStillFlushed() {
    var segmenter = SilenceEndpointSegmenter()
    let samples = speech(2)
    let result = windows(of: &segmenter, appending: samples)
    #expect(result == [0..<32_000])
}

@Test func windowsStayOnTheAbsoluteTimelineAcrossInputGaps() {
    var segmenter = SilenceEndpointSegmenter()
    var result = segmenter.append(speech(5), atFrame: 0)
    result += segmenter.append(silence(1), atFrame: 100_000)
    if let tail = segmenter.finish() { result.append(tail) }
    #expect(result == [0..<82_800, 82_800..<116_000])
}

@Test func steadyBackgroundNoiseIsStillRecognizedAsAPause() {
    var segmenter = SilenceEndpointSegmenter()
    let samples = silence(7, level: 0.012) + speech(5, level: 0.15) + silence(2, level: 0.012)
    let result = windows(of: &segmenter, appending: samples)
    #expect(result == [0..<194_800, 194_800..<224_000])
}

@Test func aLongInputDropoutEndsThePendingWindowInsteadOfBufferingSilence() {
    var segmenter = SilenceEndpointSegmenter()
    var result = segmenter.append(speech(2), atFrame: 0)
    result += segmenter.append(speech(2), atFrame: 2_000_000)
    if let tail = segmenter.finish() { result.append(tail) }
    #expect(result == [0..<32_000, 2_000_000..<2_032_000])
}

@Test func anEmptyChunkDoesNotCreateAWindow() {
    var segmenter = SilenceEndpointSegmenter()
    #expect(segmenter.append([], atFrame: 0).isEmpty)
    #expect(segmenter.finish() == nil)
}
