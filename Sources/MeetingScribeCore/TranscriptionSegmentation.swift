import Foundation

/// Splits a continuous 16 kHz mono stream into transcription windows at
/// natural pauses instead of a fixed clock interval.
///
/// The detector works on 20 ms frames with hysteresis:
/// - short speech bursts are measured by RMS energy against an adaptive
///   noise floor, so the detector survives both quiet rooms and steady
///   background noise;
/// - a window closes after at least `minimumWindowFrames` of audio once the
///   stream has been quiet for `pauseFrames`, cutting in the middle of the
///   confirmed silence so no word is split;
/// - speech that never pauses is cut at the quietest frame in the last
///   `quietSearchFrames` before `maximumWindowFrames`;
/// - long stretches of pure silence are dropped instead of being uploaded.
public struct SilenceEndpointSegmenter: Sendable {
    public struct Configuration: Sendable {
        /// Analysis frame (20 ms at 16 kHz).
        public var frameSize: Int = 320
        /// Shortest window emitted after a pause (5 s).
        public var minimumWindowFrames: Int = 80_000
        /// Longest window, even without any pause (15 s).
        public var maximumWindowFrames: Int = 240_000
        /// Quiet duration that confirms the end of an utterance (350 ms).
        public var pauseFrames: Int = 5_600
        /// Fallback search span for the quietest cut before the maximum (2 s).
        public var quietSearchFrames: Int = 32_000
        /// Silence longer than this is skipped rather than uploaded (15 s).
        public var maximumSilenceRunFrames: Int = 240_000
        /// Longest input gap that is bridged with digital silence.
        public var maximumGapFrames: Int = 960_000
        /// RMS at or below which a frame is definitely background.
        public var quietFloor: Float = 0.008
        /// RMS at or above which a frame definitely starts speech.
        public var speechFloor: Float = 0.012
        public var initialNoiseFloor: Float = 0.006
        public var maximumNoiseFloor: Float = 0.02
        public var noiseSmoothing: Float = 0.05

        public init() {}
    }

    private enum State {
        case silence
        case speech
    }

    public let configuration: Configuration
    private var state: State = .silence
    private var pending: [Float] = []
    private var pendingStartFrame: Int?
    private var analyzedFrames = 0
    private var lastSpeechEndFrame: Int?
    private var hasSpeech = false
    private var noiseFloor: Float

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        self.noiseFloor = configuration.initialNoiseFloor
    }

    /// Feeds audio that starts at an absolute 16 kHz frame position. Returned
    /// ranges are absolute frame ranges and are contiguous within a source.
    public mutating func append(_ samples: [Float], atFrame frame: Int) -> [Range<Int>] {
        guard !samples.isEmpty, frame >= 0 else { return [] }
        var output: [Range<Int>] = []
        if pendingStartFrame == nil { pendingStartFrame = frame }
        guard let start = pendingStartFrame else { return [] }
        let expectedEnd = start + pending.count
        if frame > expectedEnd {
            let gap = frame - expectedEnd
            if gap <= configuration.maximumGapFrames {
                pending.append(contentsOf: repeatElement(Float(0), count: gap))
            } else {
                // A long dropout ends the current window instead of buffering
                // minutes of digital silence.
                if !pending.isEmpty { output.append(start..<(start + pending.count)) }
                pending.removeAll(keepingCapacity: false)
                pendingStartFrame = frame
                resetAnalysis()
                pending.append(contentsOf: samples)
                output.append(contentsOf: analyzeAvailable())
                return output
            }
        } else if frame < expectedEnd {
            let overlap = expectedEnd - frame
            guard overlap < samples.count else { return output }
            pending.append(contentsOf: samples.dropFirst(overlap))
            output.append(contentsOf: analyzeAvailable())
            return output
        }
        pending.append(contentsOf: samples)
        output.append(contentsOf: analyzeAvailable())
        return output
    }

    /// Flushes the trailing audio when capture stops. Any trailing speech is
    /// returned even if it is shorter than the normal minimum window.
    public mutating func finish() -> Range<Int>? {
        defer {
            pending.removeAll()
            pendingStartFrame = nil
            resetAnalysis()
        }
        guard let start = pendingStartFrame, !pending.isEmpty else { return nil }
        return start..<(start + pending.count)
    }

    private var onsetThreshold: Float {
        max(configuration.speechFloor, noiseFloor * 3)
    }

    private var releaseThreshold: Float {
        max(configuration.quietFloor * 0.75, noiseFloor * 1.5)
    }

    private mutating func analyzeAvailable() -> [Range<Int>] {
        var output: [Range<Int>] = []
        let frameSize = configuration.frameSize
        while analyzedFrames + frameSize <= pending.count {
            let frame = pending[analyzedFrames..<(analyzedFrames + frameSize)]
            analyzedFrames += frameSize
            let rms = Float((frame.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(frameSize)).squareRoot())
            switch state {
            case .silence:
                if rms >= onsetThreshold {
                    state = .speech
                    hasSpeech = true
                    lastSpeechEndFrame = analyzedFrames
                } else {
                    let bounded = min(configuration.maximumNoiseFloor, max(0, rms))
                    noiseFloor += (bounded - noiseFloor) * configuration.noiseSmoothing
                }
            case .speech:
                if rms >= releaseThreshold { lastSpeechEndFrame = analyzedFrames }
            }

            if state == .speech, analyzedFrames >= configuration.maximumWindowFrames {
                if let last = lastSpeechEndFrame, analyzedFrames - last >= configuration.pauseFrames {
                    let pauseCut = last + configuration.pauseFrames / 2
                    if pauseCut >= configuration.minimumWindowFrames {
                        output.append(emit(prefix: pauseCut))
                        continue
                    }
                }
                output.append(emit(prefix: quietestCut()))
                continue
            }

            if state == .speech, let last = lastSpeechEndFrame,
               analyzedFrames - last >= configuration.pauseFrames {
                let cut = last + configuration.pauseFrames / 2
                if cut >= configuration.minimumWindowFrames {
                    output.append(emit(prefix: cut))
                    continue
                }
            }

            if !hasSpeech, analyzedFrames >= configuration.maximumSilenceRunFrames {
                discardPrefix(configuration.maximumSilenceRunFrames)
            }
        }
        return output
    }

    /// Picks the centre of the lowest-energy 20 ms frame in the trailing
    /// search span so continuous speech is still cut as gently as possible.
    private func quietestCut() -> Int {
        let frameSize = configuration.frameSize
        let upper = max(0, analyzedFrames - frameSize)
        let lower = max(0, analyzedFrames - configuration.quietSearchFrames)
        var bestStart = lower
        var bestEnergy = Double.greatestFiniteMagnitude
        var cursor = lower
        while cursor <= upper {
            let energy = pending[cursor..<(cursor + frameSize)].reduce(0.0) { $0 + Double($1) * Double($1) }
            if energy < bestEnergy {
                bestEnergy = energy
                bestStart = cursor
            }
            cursor += frameSize
        }
        return min(analyzedFrames, max(frameSize, bestStart + frameSize / 2))
    }

    private mutating func emit(prefix: Int) -> Range<Int> {
        let start = pendingStartFrame ?? 0
        let range = start..<(start + prefix)
        discardPrefix(prefix)
        return range
    }

    private mutating func discardPrefix(_ count: Int) {
        let removed = min(count, pending.count)
        guard removed > 0 else { return }
        pending.removeFirst(removed)
        if let start = pendingStartFrame { pendingStartFrame = start + removed }
        resetAnalysis()
    }

    private mutating func resetAnalysis() {
        analyzedFrames = 0
        lastSpeechEndFrame = nil
        hasSpeech = false
        state = .silence
    }
}
