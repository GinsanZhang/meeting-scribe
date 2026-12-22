import Foundation
#if canImport(CoreML)
import CoreML
#endif

/// Splits a 16 kHz mono mixture into up to two speaker tracks so overlapping
/// speech can be recognised separately. Implementations must return tracks of
/// the same length as the input (or a prefix-aligned track set no longer than
/// the input) and must not invent audio for silent output.
public protocol SpeechSeparating: Sendable {
    /// Maximum input accepted by one call, in 16 kHz samples.
    var maximumSamples: Int { get }
    /// Separates `samples` (at most `maximumSamples`) into two tracks.
    func separate(_ samples: [Float]) async throws -> [[Float]]
}

public enum SpeechSeparationError: Error, LocalizedError, Equatable, Sendable {
    case modelNotInstalled
    case inputTooLong
    case downloadFailed
    case corruptedModel
    case invalidModelOutput

    public var errorDescription: String? {
        switch self {
        case .modelNotInstalled: return "人声分离模型尚未安装。"
        case .inputTooLong: return "单次人声分离音频超过模型窗口长度。"
        case .downloadFailed: return "人声分离模型下载失败，请检查网络后重试。"
        case .corruptedModel: return "人声分离模型文件不完整，请重新下载。"
        case .invalidModelOutput: return "人声分离模型输出格式不符合预期。"
        }
    }
}

/// Pure analysis helpers around separation output, kept free of Core ML so the
/// overlap decision and track ordering can be unit-tested with synthetic data.
public enum SpeechSeparationAnalysis {
    public struct Overlap: Equatable, Sendable {
        /// Track assigned to the lower-pitched voice.
        public let lower: [Float]
        /// Track assigned to the higher-pitched voice.
        public let higher: [Float]
    }

    /// RMS below which a track is treated as containing no usable speech.
    public static let silenceFloor: Float = 0.006
    /// Minimum share of the mixture RMS each track must retain for overlap.
    public static let minimumActivityRatio: Float = 0.12

    /// Returns ordered tracks when both separated tracks carry real energy
    /// relative to the mixture; otherwise returns nil so callers keep transcribing
    /// the untouched mixture.
    public static func overlap(in tracks: [[Float]], mixture: [Float]) -> Overlap? {
        guard tracks.count >= 2, !mixture.isEmpty else { return nil }
        let first = tracks[0]
        let second = tracks[1]
        let length = min(first.count, second.count, mixture.count)
        guard length > 0 else { return nil }
        let firstRMS = rms(first, length: length)
        let secondRMS = rms(second, length: length)
        let mixtureRMS = rms(mixture, length: length)
        guard mixtureRMS >= silenceFloor else { return nil }
        let threshold = max(silenceFloor, mixtureRMS * minimumActivityRatio)
        guard firstRMS >= threshold, secondRMS >= threshold else { return nil }
        let firstPitch = dominantPitch(first)
        let secondPitch = dominantPitch(second)
        if let firstPitch, let secondPitch, firstPitch > secondPitch {
            return Overlap(lower: second, higher: first)
        }
        return Overlap(lower: first, higher: second)
    }

    public static func rms(_ samples: [Float], length: Int? = nil) -> Float {
        let count = min(length ?? samples.count, samples.count)
        guard count > 0 else { return 0 }
        let total = samples[0..<count].reduce(0.0) { $0 + Double($1) * Double($1) }
        return Float((total / Double(count)).squareRoot())
    }

    /// Median autocorrelation pitch estimate over voiced 40 ms frames.
    /// Returns nil when no frame is periodic enough to be confident.
    public static func dominantPitch(_ samples: [Float], sampleRate: Double = 16_000) -> Float? {
        let frameLength = 640
        let hop = 320
        let minimumLag = Int(sampleRate / 400)
        let maximumLag = Int(sampleRate / 70)
        guard samples.count > frameLength + maximumLag else { return nil }
        var estimates: [Float] = []
        var offset = 0
        while offset + frameLength + maximumLag <= samples.count {
            defer { offset += hop }
            let frame = samples[offset..<(offset + frameLength)]
            let energy = frame.reduce(0.0) { $0 + Double($1) * Double($1) }
            guard energy / Double(frameLength) >= Double(silenceFloor * silenceFloor) else { continue }
            var bestLag = 0
            var bestCorrelation = 0.0
            for lag in minimumLag...maximumLag {
                var sum = 0.0
                for index in 0..<(frameLength - lag) {
                    sum += Double(samples[offset + index]) * Double(samples[offset + index + lag])
                }
                if sum > bestCorrelation {
                    bestCorrelation = sum
                    bestLag = lag
                }
            }
            guard bestLag > 0, bestCorrelation >= energy * 0.45 else { continue }
            estimates.append(Float(sampleRate / Double(bestLag)))
        }
        guard estimates.count >= 2 else { return nil }
        let sorted = estimates.sorted()
        return sorted[sorted.count / 2]
    }
}

/// Downloads, verifies and compiles the on-device two-speaker separation model
/// (MossFormer2_SS_16K Core ML conversion, Apache-2.0).
public actor SpeechSeparationModelStore {
    public static let shared = SpeechSeparationModelStore()
    public static let modelID = "mossformer2-ss-16k-coreml"
    public static let maximumSamples = 48_000
    static let expectedModelBytes = 10_820_837
    static let expectedWeightBytes = 187_584_512
    static let packageFolder = "MossFormer2SS"
    static let sourcePaths = [
        "model.mlpackage/Manifest.json",
        "model.mlpackage/Data/com.apple.CoreML/model.mlmodel",
        "model.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
    ]
    static let baseURLs = [
        "https://hf-mirror.com/kkk4oru/mossformer2-ss-16k-coreml/resolve/main/",
        "https://huggingface.co/kkk4oru/mossformer2-ss-16k-coreml/resolve/main/"
    ]

    private let root: URL
    private var installing = false

    public init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.root = rootDirectory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.root = support.appendingPathComponent("com.meeting-scribe.app/Models/\(Self.packageFolder)")
        }
    }

    public nonisolated var packageURL: URL { root.appendingPathComponent("model.mlpackage") }
    public nonisolated var compiledURL: URL { root.appendingPathComponent("MossFormer2SS.mlmodelc") }

    public func isInstalled() -> Bool {
        Self.isPackageComplete(at: packageURL) && FileManager.default.fileExists(atPath: compiledURL.path)
    }

    static func isPackageComplete(at packageURL: URL) -> Bool {
        func size(_ relative: String) -> Int? {
            let attributes = try? FileManager.default.attributesOfItem(atPath: packageURL.appendingPathComponent(relative).path)
            return (attributes?[.size] as? NSNumber)?.intValue
        }
        guard let manifest = size("Manifest.json"), manifest > 0,
              let model = size("Data/com.apple.CoreML/model.mlmodel"), model == expectedModelBytes,
              let weights = size("Data/com.apple.CoreML/weights/weight.bin"), weights == expectedWeightBytes else {
            return false
        }
        return true
    }

    public func install(progress: @Sendable (Double) -> Void = { _ in }) async throws {
        if isInstalled() { progress(1); return }
        if installing { throw SpeechSeparationError.downloadFailed }
        installing = true
        defer { installing = false }
        let manager = FileManager.default
        try? manager.createDirectory(at: root, withIntermediateDirectories: true)
        let attempts = Self.sourcePaths.count
        var completed = 0
        for relative in Self.sourcePaths {
            let destination = packageURL.appendingPathComponent(relative)
            let expected: Int
            switch relative {
            case Self.sourcePaths[1]: expected = Self.expectedModelBytes
            case Self.sourcePaths[2]: expected = Self.expectedWeightBytes
            default: expected = 0
            }
            let existing = (try? manager.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber
            if let existing, (expected == 0 ? existing.intValue > 0 : existing.intValue == expected) {
                completed += 1
                progress(Double(completed) / Double(attempts))
                continue
            }
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            var lastError: Error?
            var saved = false
            for base in Self.baseURLs {
                guard let url = URL(string: base + relative) else { continue }
                do {
                    let (temporary, response) = try await URLSession.shared.download(from: url)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        lastError = SpeechSeparationError.downloadFailed
                        continue
                    }
                    try? manager.removeItem(at: destination)
                    try manager.moveItem(at: temporary, to: destination)
                    saved = true
                    break
                } catch {
                    lastError = error
                }
            }
            guard saved else { throw lastError ?? SpeechSeparationError.downloadFailed }
            let downloaded = ((try? manager.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.intValue ?? 0
            guard downloaded > 0, expected == 0 || downloaded == expected else {
                try? manager.removeItem(at: destination)
                throw SpeechSeparationError.corruptedModel
            }
            completed += 1
            progress(Double(completed) / Double(attempts))
        }
        progress(1)
        _ = try? await makeSeparator()
    }

    public func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    public func makeSeparator() async throws -> any SpeechSeparating {
        guard Self.isPackageComplete(at: packageURL) else { throw SpeechSeparationError.modelNotInstalled }
        let manager = FileManager.default
        let compiled: URL
        if manager.fileExists(atPath: compiledURL.path) {
            compiled = compiledURL
        } else {
            let temporary = try await Task.detached(priority: .userInitiated) {
                try MLModel.compileModel(at: self.packageURL)
            }.value
            try? manager.removeItem(at: compiledURL)
            try manager.moveItem(at: temporary, to: compiledURL)
            compiled = compiledURL
        }
        return try MossFormer2Separator(compiledURL: compiled)
    }
}

/// Core ML wrapper for the fixed-window (3 s, 48 000 samples) MossFormer2 separation model.
public final class MossFormer2Separator: SpeechSeparating, @unchecked Sendable {
    public let maximumSamples = SpeechSeparationModelStore.maximumSamples
    #if canImport(CoreML)
    private let model: MLModel
    private let queue = DispatchQueue(label: "meeting-scribe.speech-separation")

    public init(compiledURL: URL) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        self.model = try MLModel(contentsOf: compiledURL, configuration: configuration)
    }

    public func separate(_ samples: [Float]) async throws -> [[Float]] {
        try Task.checkCancellation()
        guard !samples.isEmpty, samples.count <= maximumSamples else { throw SpeechSeparationError.inputTooLong }
        let input = samples
        let model = self.model
        let queue = self.queue
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try Self.run(model: model, samples: input))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func run(model: MLModel, samples: [Float]) throws -> [[Float]] {
        var padded = samples
        let window = SpeechSeparationModelStore.maximumSamples
        if padded.count < window {
            padded.append(contentsOf: repeatElement(Float(0), count: window - padded.count))
        }
        let inputType = model.modelDescription.inputDescriptionsByName["wave"]?.multiArrayConstraint?.dataType ?? .float32
        let input = try MLMultiArray(shape: [1, NSNumber(value: window)], dataType: inputType == .float16 ? .float16 : .float32)
        if inputType == .float16 {
            let raw = input.dataPointer.bindMemory(to: UInt16.self, capacity: input.count)
            for index in 0..<min(input.count, padded.count) { raw[index] = Float16(padded[index]).bitPattern }
        } else {
            let raw = input.dataPointer.bindMemory(to: Float.self, capacity: input.count)
            for index in 0..<min(input.count, padded.count) { raw[index] = padded[index] }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["wave": input])
        let output = try model.prediction(from: provider)
        guard let tracks = output.featureValue(for: "tracks")?.multiArrayValue, tracks.count >= 2 * window else {
            throw SpeechSeparationError.invalidModelOutput
        }
        var first = [Float](repeating: 0, count: samples.count)
        var second = [Float](repeating: 0, count: samples.count)
        if tracks.dataType == .float16 {
            let raw = tracks.dataPointer.bindMemory(to: UInt16.self, capacity: tracks.count)
            for index in 0..<samples.count {
                first[index] = Float(Float16(bitPattern: raw[index]))
                second[index] = Float(Float16(bitPattern: raw[window + index]))
            }
        } else {
            let raw = tracks.dataPointer.bindMemory(to: Float.self, capacity: tracks.count)
            for index in 0..<samples.count {
                first[index] = raw[index]
                second[index] = raw[window + index]
            }
        }
        // The converted graph leaves the upstream decoder's RMS rescaling to
        // the host; scale each track back to the mixture loudness over the real
        // (non-padded) samples so downstream ASR receives normal levels.
        let target = SpeechSeparationAnalysis.rms(samples)
        func scaled(_ track: [Float]) -> [Float] {
            let current = SpeechSeparationAnalysis.rms(track)
            guard target > 0, current > 0, current.isFinite, target.isFinite else { return track }
            let gain = target / current
            return track.map { $0 * gain }
        }
        return [scaled(first), scaled(second)]
    }
    #else
    public init(compiledURL: URL) throws { throw SpeechSeparationError.modelNotInstalled }
    public func separate(_ samples: [Float]) async throws -> [[Float]] { throw SpeechSeparationError.modelNotInstalled }
    #endif
}

/// Loads the compiled model on first use so recording can start without
/// blocking on a multi-second Core ML load. Failures propagate to the caller
/// so the session can fall back to transcribing the mixture.
public actor LazySpeechSeparator: SpeechSeparating {
    public nonisolated let maximumSamples = SpeechSeparationModelStore.maximumSamples
    private let store: SpeechSeparationModelStore
    private var loaded: (any SpeechSeparating)?

    public init(store: SpeechSeparationModelStore = .shared) {
        self.store = store
    }

    public func separate(_ samples: [Float]) async throws -> [[Float]] {
        if loaded == nil {
            loaded = try await store.makeSeparator()
        }
        guard let loaded else { throw SpeechSeparationError.modelNotInstalled }
        return try await loaded.separate(samples)
    }
}
