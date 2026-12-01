import Foundation
import SpeakerKit
import WhisperKit
import MeetingScribeCore

/// One diarized stretch of speech. Times are seconds relative to the
/// audio chunk that was diarized.
struct DiarizedSegment: Sendable {
    /// Nil when the speaker could not be matched to a cluster.
    let speakerId: Int?
    let start: TimeInterval
    let end: TimeInterval
}

enum DiarizationError: Error, LocalizedError {
    case notPrepared

    var errorDescription: String? {
        switch self {
        case .notPrepared: return "声纹引擎尚未加载"
        }
    }
}

protocol SpeakerDiarizer: Actor {
    func prepare() async throws
    /// Diarize 16 kHz mono samples. Pass the expected speaker count when
    /// known (line-up in a small meeting); nil lets the model decide.
    func diarize(samples: [Float], expectedSpeakers: Int?) async throws -> [DiarizedSegment]
}

/// On-device diarization via SpeakerKit (Pyannote backend, same Swift
/// package as WhisperKit). Runs on audio chunks after transcription;
/// the session aligns its segments onto the transcript by time overlap.
/// v2: run diarization concurrently with transcription (see WhisperAX's
/// concurrent mode) and use `addSpeakerInfo(to:strategy:)` for word-level
/// labels once word timings are enabled in DecodingOptions.
actor SpeakerKitDiarizer: SpeakerDiarizer {
    static let modelRevision = "556fc52a13327837688f02289457cded017802e9"
    // Match the pinned SDK's OS-dependent model defaults, so incompatible embeddings
    // cannot silently share the same saved reference identifier.
    static var voiceModelID: String {
        let segmenter: String
        if #available(macOS 15, *) { segmenter = "W8A16" } else { segmenter = "W32A32" }
        return "argmaxinc/speakerkit-coreml@\(modelRevision)/segmenter-pyannote-v3-\(segmenter)/embedder-pyannote-v3-W8A16/clusterer-pyannote-v4-W32A32"
    }
    private var kit: SpeakerKit?
    private let expectedSpeakers: Int?
    private let downloadBase: URL?

    init(expectedSpeakers: Int? = nil, downloadBase: URL? = nil) {
        self.expectedSpeakers = expectedSpeakers
        self.downloadBase = downloadBase
    }

    func prepare() async throws {
        if kit != nil { return }
        let root = try downloadBase ?? LocalModelFiles.directory()
        kit = try await SpeakerKit(PyannoteConfig(downloadBase: root.path, downloadRevision: Self.modelRevision, load: true, verbose: false))
    }

    func diarize(samples: [Float], expectedSpeakers: Int?) async throws -> [DiarizedSegment] {
        guard let kit else { throw DiarizationError.notPrepared }
        let options: (any DiarizationOptions)? = expectedSpeakers.map {
            PyannoteDiarizationOptions(numberOfSpeakers: $0)
        }
        let result = try await kit.diarize(audioArray: samples, options: options)
        return result.segments.map { segment in
            DiarizedSegment(
                speakerId: segment.speaker.speakerId,
                start: TimeInterval(segment.startTime),
                end: TimeInterval(segment.endTime)
            )
        }
    }
}

extension SpeakerKitDiarizer: SpeakerAnalyzing {
    var modelID: String { Self.voiceModelID }
    func analyze(_ samples: [Float]) async throws -> [SpeakerActivity] {
        guard let kit else { throw DiarizationError.notPrepared }
        let options: (any DiarizationOptions)? = expectedSpeakers.map { PyannoteDiarizationOptions(numberOfSpeakers: $0) }
        let result = try await kit.diarize(audioArray: samples, options: options)
        return result.segments.compactMap { segment in
            guard let id = segment.speaker.speakerId else { return nil }
            return SpeakerActivity(localID: id,
                            start: Double(segment.startTime), end: Double(segment.endTime),
                            embedding: result.speakerCentroidEmbeddings[id])
        }
    }

    func voiceObservation(_ samples: [Float]) async throws -> VoiceObservation {
        guard samples.count >= 48_000, samples.allSatisfy(\.isFinite) else { throw VoiceReferenceError.insufficientQuality }
        let rms = Float(sqrt(samples.reduce(Double(0)) { $0 + Double($1) * Double($1) } / Double(samples.count)))
        let clipped = Float(samples.filter { abs($0) >= 0.98 }.count) / Float(samples.count)
        guard rms >= 0.01, clipped <= 0.05 else { throw VoiceReferenceError.insufficientQuality }
        try await prepare()
        guard let kit else { throw DiarizationError.notPrepared }
        let result = try await kit.diarize(audioArray: samples)
        let ids = Set(result.segments.compactMap { $0.speaker.speakerId })
        guard ids.count == 1, let id = ids.first, let embedding = result.speakerCentroidEmbeddings[id] else { throw VoiceReferenceError.insufficientQuality }
        let duration = result.segments.reduce(Double(0)) { sum, segment in
            sum + max(0, min(Double(samples.count) / 16_000, Double(segment.endTime)) - max(0, Double(segment.startTime)))
        }
        return VoiceObservation(embedding: embedding, modelID: Self.voiceModelID, duration: duration, rms: rms, hasOverlap: false, clippedFraction: clipped)
    }
}

/// Assigns a speaker to a transcript segment by maximum time overlap
/// with the diarization result. Falls back to `.unknown` when nothing
/// overlaps (e.g. diarization failed for that chunk).
enum DiarizationAligner {
    static func label(for segment: TranscriptSegment, in diarized: [DiarizedSegment]) -> SpeakerLabel {
        var best: DiarizedSegment?
        var bestOverlap: TimeInterval = 0
        for candidate in diarized {
            let overlap = min(segment.end, candidate.end) - max(segment.start, candidate.start)
            if overlap > bestOverlap {
                bestOverlap = overlap
                best = candidate
            }
        }
        guard let best, let speakerId = best.speakerId else { return .unknown }
        return .numbered(speakerId)
    }
}
