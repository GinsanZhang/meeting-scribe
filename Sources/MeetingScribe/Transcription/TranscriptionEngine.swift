import Foundation
import WhisperKit
import MeetingScribeCore

enum TranscriptionError: Error, LocalizedError {
    case notPrepared

    var errorDescription: String? {
        switch self {
        case .notPrepared: return "转录引擎尚未加载"
        }
    }
}

protocol TranscriptionEngine: Actor {
    func prepare() async throws
    /// Transcribe 16 kHz mono samples. Segment start/end are relative
    /// to the start of `samples`.
    func transcribe(samples: [Float]) async throws -> [TranscriptionResult]
}

/// On-device Whisper via WhisperKit (Core ML on the Neural Engine).
/// Default model is the multilingual base (~145 MB); switch to
/// "large-v3-v20240930_626MB" in Settings for maximum accuracy,
/// "openai_whisper-tiny" for the fastest debug loop.
actor WhisperKitEngine: TranscriptionEngine {
    let contextLookback: TimeInterval = 24
    private var pipe: WhisperKit?
    private let model: String
    private let downloadBase: URL?

    init(model: String = "openai_whisper-base", downloadBase: URL? = nil) {
        self.model = model
        self.downloadBase = downloadBase
    }

    func prepare() async throws {
        if pipe != nil { return }
        let root = try downloadBase ?? LocalModelFiles.directory()
        let config = WhisperKitConfig(model: model, downloadBase: root, verbose: false, prewarm: true, load: true)
        pipe = try await WhisperKit(config)
    }

    func transcribe(samples: [Float]) async throws -> [TranscriptionResult] {
        guard let pipe else { throw TranscriptionError.notPrepared }
        return try await pipe.transcribe(audioArray: samples, decodeOptions: DecodingOptions(
            task: .transcribe, detectLanguage: true, skipSpecialTokens: true, wordTimestamps: true
        ))
    }
}

extension WhisperKitEngine: SpeechRecognizing {
    func recognize(_ samples: [Float]) async throws -> [RecognizedSpeech] {
        let results = try await transcribe(samples: samples)
        return results.flatMap(\.segments).filter { $0.noSpeechProb < 0.6 }.map {
            RecognizedSpeech(text: $0.text, start: Double($0.start), end: Double($0.end), words: ($0.words ?? []).map {
                RecognizedWord(text: $0.word, start: Double($0.start), end: Double($0.end))
            })
        }
    }
}
