import Foundation
import AVFoundation
import MeetingScribeCore

/// Offline transcription benchmark: compares the legacy fixed 6 s clock
/// windowing (`fixed`) with the silence-endpoint segmenter (`vad`) on an
/// annotated corpus and reports CER plus key-term hit rate.
///
/// Corpus manifest (JSON):
/// {
///   "model": "Qwen/Qwen3-ASR-1.7B",
///   "glossary": ["夏总=下属,下总"],
///   "cases": [
///     {
///       "id": "case-001",
///       "audio": "samples/case-001.wav",
///       "start": 0,
///       "end": 12.5,
///       "reference": "人工标注的原文",
///       "terms": ["夏总", "订单"]
///     }
///   ]
/// }
/// `audio` accepts 16 kHz mono WAVE/CAF/AIFF or raw float32 little-endian
/// `.pcm` tracks written by Meeting Scribe; relative paths resolve against
/// the manifest directory. `start`/`end` are optional seconds.
struct BenchmarkManifest: Decodable {
    struct Case: Decodable {
        let id: String
        let audio: String
        let start: Double?
        let end: Double?
        let reference: String
        let terms: [String]?
    }

    let model: String?
    let glossary: [String]?
    let cases: [Case]
}

enum Engine: String, CaseIterable {
    case fixed
    case vad
}

struct EngineResult: Codable {
    let engine: String
    let windows: Int
    let audioSeconds: Double
    let requestSeconds: Double
    let failedWindows: Int
    let cer: Double?
    let edits: Int?
    let referenceCharacters: Int
    let termHits: Int
    let termTotal: Int
    let missingTerms: [String]
    let hypothesis: String
    let errors: [String]
}

struct CaseReport: Codable {
    let id: String
    let reference: String
    let terms: [String]
    let engines: [EngineResult]
}

struct BenchmarkReport: Codable {
    let manifest: String
    let model: String
    let dryRun: Bool
    let generatedAt: String
    let cases: [CaseReport]
}

enum BenchmarkError: LocalizedError {
    case usage(String)
    case missingKey
    case invalidManifest(String)
    case unsupportedAudio(String)
    case invalidRange(String)

    var errorDescription: String? {
        switch self {
        case .usage(let text): return text
        case .missingKey:
            return "缺少 API Key：设置 MEETING_SCRIBE_TEST_SILICONFLOW_KEY，或显式传入 --use-app-key 读取应用凭据。"
        case .invalidManifest(let text): return "基准清单无效：\(text)"
        case .unsupportedAudio(let text): return text
        case .invalidRange(let text): return "音频区间无效：\(text)"
        }
    }
}

@main struct TranscriptionBenchmark {
    static let usage = """
    用法：sh scripts/run-transcription-benchmark.sh <manifest.json> [选项]

    选项：
      --engine both|fixed|vad   对比引擎（默认 both；每个引擎都会单独调用在线服务）
      --model <id>              覆盖清单中的模型
      --timeout <秒>            单次请求超时（默认 90）
      --use-app-key             Key 缺失时读取本机应用凭据中的 siliconFlow 密钥
      --dry-run                 只做分段并打印窗口，不调用在线服务
      --out <report.json>       写入机器可读的完整报告
      -h, --help                显示本说明

    清单（JSON）：
      {
        "model": "Qwen/Qwen3-ASR-1.7B",
        "glossary": ["夏总=下属,下总"],
        "cases": [
          { "id": "001", "audio": "a.wav", "start": 0, "end": 12.5,
            "reference": "人工标注的原文", "terms": ["夏总", "订单"] }
        ]
      }
    音频支持 16 kHz 单声道 WAV/CAF/AIFF 或 Meeting Scribe 的 float32 `.pcm`。
    """

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("基准运行失败：\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private struct Options {
        var manifestPath = ""
        var engines: [Engine] = [.fixed, .vad]
        var model: String?
        var timeout: TimeInterval = 90
        var useAppKey = false
        var dryRun = false
        var outPath: String?
    }

    private static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-h", "--help":
                print(usage)
                exit(EXIT_SUCCESS)
            case "--engine":
                index += 1
                guard index < arguments.count else { throw BenchmarkError.usage(usage) }
                switch arguments[index] {
                case "both": options.engines = [.fixed, .vad]
                case "fixed": options.engines = [.fixed]
                case "vad": options.engines = [.vad]
                default: throw BenchmarkError.usage("未知引擎：\(arguments[index])")
                }
            case "--model":
                index += 1
                guard index < arguments.count else { throw BenchmarkError.usage(usage) }
                options.model = arguments[index]
            case "--timeout":
                index += 1
                guard index < arguments.count, let value = TimeInterval(arguments[index]), value > 0 else {
                    throw BenchmarkError.usage("--timeout 需要正数秒数")
                }
                options.timeout = value
            case "--use-app-key": options.useAppKey = true
            case "--dry-run": options.dryRun = true
            case "--out":
                index += 1
                guard index < arguments.count else { throw BenchmarkError.usage(usage) }
                options.outPath = arguments[index]
            default:
                if argument.hasPrefix("--") { throw BenchmarkError.usage("未知选项：\(argument)\n\n\(usage)") }
                guard options.manifestPath.isEmpty else { throw BenchmarkError.usage(usage) }
                options.manifestPath = argument
            }
            index += 1
        }
        guard !options.manifestPath.isEmpty else { throw BenchmarkError.usage(usage) }
        return options
    }

    private static func run() async throws {
        let options = try parse(Array(CommandLine.arguments.dropFirst()))
        let manifestURL = URL(fileURLWithPath: options.manifestPath)
        let manifest: BenchmarkManifest
        do {
            manifest = try JSONDecoder().decode(BenchmarkManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            throw BenchmarkError.invalidManifest(error.localizedDescription)
        }
        guard !manifest.cases.isEmpty else { throw BenchmarkError.invalidManifest("cases 为空") }
        let model = options.model ?? manifest.model ?? SiliconFlowSpeechRecognizer.modelID
        let glossary = TranscriptionGlossary(entries: manifest.glossary ?? [])
        let glossaryTerms = derivedTerms(manifest.glossary ?? [])

        var recognizer: SiliconFlowSpeechRecognizer?
        if !options.dryRun {
            let key = try loadKey(useAppKey: options.useAppKey)
            let instance = SiliconFlowSpeechRecognizer(apiKey: key, modelID: model, requestTimeout: options.timeout)
            try await instance.prepare()
            recognizer = instance
        }

        let root = manifestURL.deletingLastPathComponent()
        var reports: [CaseReport] = []
        print("转录基准：\(manifestURL.lastPathComponent) · \(manifest.cases.count) 例 · 模型 \(model)\(options.dryRun ? " · dry-run" : "")")
        print("术语表：\(glossaryTerms.isEmpty ? "无" : glossaryTerms.joined(separator: "、"))")
        print("")
        print(tableHeader())

        for testCase in manifest.cases {
            let audioURL = URL(fileURLWithPath: testCase.audio, relativeTo: root).standardizedFileURL
            let full = try loadAudio(audioURL)
            let startFrame = max(0, Int(((testCase.start ?? 0) * 16_000).rounded()))
            let endFrame = min(full.count, Int(((testCase.end ?? Double(full.count) / 16_000) * 16_000).rounded()))
            guard endFrame > startFrame else {
                throw BenchmarkError.invalidRange("\(testCase.id) 的 start/end 超出音频长度 \(Double(full.count) / 16_000) 秒")
            }
            let audio = Array(full[startFrame..<endFrame])
            let terms = testCase.terms ?? glossaryTerms
            let referenceCharacters = normalized(testCase.reference)
            let referenceText = String(referenceCharacters)
            var engineResults: [EngineResult] = []
            var windowSummaries: [String] = []

            for engine in options.engines {
                let windows = windows(for: engine, samples: audio)
                let windowsSummary = windows.map { String(format: "%.2f", Double($0.count) / 16_000) }.joined(separator: "+")
                windowSummaries.append(windowsSummary)
                var pieces: [String] = []
                var errors: [String] = []
                var requestSeconds = 0.0

                if let recognizer {
                    for window in windows {
                        var chunk = Array(audio[window])
                        if chunk.count < 96_000 { chunk += [Float](repeating: 0, count: 96_000 - chunk.count) }
                        let clock = ContinuousClock.now
                        do {
                            let results = try await recognizer.recognize(chunk)
                            pieces.append(results.map(\.text).joined())
                        } catch {
                            let start = Double(window.lowerBound) / 16_000
                            let end = Double(window.upperBound) / 16_000
                            errors.append(String(format: "%.2f–%.2fs 窗口失败：%@", start, end, error.localizedDescription))
                        }
                        requestSeconds += seconds(clock.duration(to: ContinuousClock.now))
                    }
                }
                let hypothesis = pieces.map { glossary.correcting($0) }.joined()
                let failed = errors.count
                var edits: Int?
                var cer: Double?
                var termHits = 0
                var termTotal = 0
                var missingTerms: [String] = []
                if !options.dryRun && failed == 0 {
                    let hypothesisCharacters = normalized(hypothesis)
                    let distance = editDistance(referenceCharacters, hypothesisCharacters)
                    edits = distance
                    cer = referenceCharacters.isEmpty ? 0 : Double(distance) / Double(referenceCharacters.count)
                    let hypothesisText = String(hypothesisCharacters)
                    for term in terms {
                        let normalizedTerm = String(normalized(term))
                        guard !normalizedTerm.isEmpty else { continue }
                        let expected = occurrences(of: normalizedTerm, in: referenceText)
                        guard expected > 0 else { continue }
                        termTotal += expected
                        termHits += min(expected, occurrences(of: normalizedTerm, in: hypothesisText))
                        if occurrences(of: normalizedTerm, in: hypothesisText) < expected { missingTerms.append(term) }
                    }
                }
                let result = EngineResult(
                    engine: engine.rawValue,
                    windows: windows.count,
                    audioSeconds: Double(audio.count) / 16_000,
                    requestSeconds: requestSeconds,
                    failedWindows: failed,
                    cer: cer,
                    edits: edits,
                    referenceCharacters: referenceCharacters.count,
                    termHits: termHits,
                    termTotal: termTotal,
                    missingTerms: missingTerms,
                    hypothesis: hypothesis,
                    errors: errors
                )
                engineResults.append(result)
                print(row(testCase.id, result, dryRun: options.dryRun))
            }

            print("")
            print("【\(testCase.id)】参考：\(testCase.reference)")
            for (result, summary) in zip(engineResults, windowSummaries) {
                if !summary.isEmpty { print("  [\(result.engine)] 分段(秒)：\(summary)") }
                let text = options.dryRun ? "（dry-run，未识别）" : (result.hypothesis.isEmpty ? "（空）" : result.hypothesis)
                print("  [\(result.engine)] 识别：\(text)")
                if !result.missingTerms.isEmpty { print("  [\(result.engine)] 缺失术语：\(result.missingTerms.joined(separator: "、"))") }
                for error in result.errors { print("  [\(result.engine)] \(error)") }
            }
            print("")
            reports.append(CaseReport(id: testCase.id, reference: testCase.reference, terms: terms, engines: engineResults))
        }

        printSummary(reports, engines: options.engines, dryRun: options.dryRun)

        if let outPath = options.outPath {
            let formatter = ISO8601DateFormatter()
            let report = BenchmarkReport(manifest: manifestURL.path, model: model, dryRun: options.dryRun,
                                         generatedAt: formatter.string(from: Date()), cases: reports)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(report).write(to: URL(fileURLWithPath: outPath))
            print("\n报告写入：\(outPath)")
        }

        let failures = reports.flatMap(\.engines).filter { $0.failedWindows > 0 }
        if !failures.isEmpty { exit(EXIT_FAILURE) }
    }

    // MARK: - Segmentation engines

    private static func windows(for engine: Engine, samples: [Float]) -> [Range<Int>] {
        switch engine {
        case .fixed:
            return fixedClockWindows(samples)
        case .vad:
            var segmenter = SilenceEndpointSegmenter()
            var windows = segmenter.append(samples, atFrame: 0)
            if let tail = segmenter.finish() { windows.append(tail) }
            return windows
        }
    }

    /// Legacy behavior before silence-endpoint segmentation: non-overlapping
    /// 6 s windows, cut at the quietest 100 ms block inside the final 2 s.
    private static func fixedClockWindows(_ samples: [Float]) -> [Range<Int>] {
        var windows: [Range<Int>] = []
        var cursor = 0
        while cursor + 96_000 <= samples.count {
            let chunk = Array(samples[cursor..<(cursor + 96_000)])
            let length = legacyQuietBoundary(chunk)
            windows.append(cursor..<(cursor + length))
            cursor += length
        }
        if cursor < samples.count { windows.append(cursor..<samples.count) }
        return windows
    }

    private static func legacyQuietBoundary(_ samples: [Float]) -> Int {
        let width = 1_600
        var bestEnergy = 0.008 * 0.008
        var boundary = 96_000
        for start in stride(from: 64_000, through: 94_400, by: width) {
            let energy = samples[start..<(start + width)].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(width)
            if energy <= bestEnergy { bestEnergy = energy; boundary = start + width / 2 }
        }
        return boundary
    }

    // MARK: - Corpus helpers

    private static func loadAudio(_ url: URL) throws -> [Float] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw BenchmarkError.unsupportedAudio("音频不存在：\(url.path)")
        }
        if url.pathExtension.lowercased() == "pcm" {
            let data = try Data(contentsOf: url)
            guard data.count % 4 == 0 else { throw BenchmarkError.unsupportedAudio("PCM 文件长度不是 4 字节整数倍：\(url.lastPathComponent)") }
            let count = data.count / 4
            let samples = data.withUnsafeBytes { raw -> [Float] in
                (0..<count).map { index in
                    Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)))
                }
            }
            return samples
        }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) }
        catch { throw BenchmarkError.unsupportedAudio("无法读取音频 \(url.lastPathComponent)：\(error.localizedDescription)") }
        guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1 else {
            throw BenchmarkError.unsupportedAudio(
                "音频需要 16 kHz 单声道（当前 \(file.processingFormat.sampleRate) Hz / \(file.processingFormat.channelCount) 声道）：\(url.lastPathComponent)。"
                + "可用 afconvert -f WAVE -d LEI16@16000 -c 1 输入 输出.wav 转换。")
        }
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw BenchmarkError.unsupportedAudio("音频为空：\(url.lastPathComponent)")
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private static func loadKey(useAppKey: Bool) throws -> String {
        if let value = ProcessInfo.processInfo.environment["MEETING_SCRIBE_TEST_SILICONFLOW_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            return value
        }
        guard useAppKey else { throw BenchmarkError.missingKey }
        let path = NSHomeDirectory() + "/Library/Application Support/com.meeting-scribe.app/Credentials/providers.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = object["siliconFlow"] as? String,
              !key.isEmpty else { throw BenchmarkError.missingKey }
        return key
    }

    private static func derivedTerms(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        return entries.compactMap { raw -> String? in
            guard let first = raw.split(whereSeparator: { $0 == "=" || $0 == "＝" || $0 == ":" || $0 == "：" }).first else { return nil }
            let term = first.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seen.insert(term).inserted else { return nil }
            return term
        }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }

    // MARK: - Scoring

    /// Characters and digits only, width/case folded, so punctuation and
    /// spacing choices do not affect CER.
    private static func normalized(_ text: String) -> [Character] {
        let folded = text.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "zh_CN"))
        return folded.filter { $0.isLetter || $0.isNumber }
    }

    private static func editDistance(_ reference: [Character], _ hypothesis: [Character]) -> Int {
        if reference.isEmpty { return hypothesis.count }
        if hypothesis.isEmpty { return reference.count }
        var previous = Array(0...hypothesis.count)
        var current = [Int](repeating: 0, count: hypothesis.count + 1)
        for i in 1...reference.count {
            current[0] = i
            let referenceCharacter = reference[i - 1]
            for j in 1...hypothesis.count {
                let substitution = previous[j - 1] + (referenceCharacter == hypothesis[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
            }
            swap(&previous, &current)
        }
        return previous[hypothesis.count]
    }

    private static func occurrences(of term: String, in text: String) -> Int {
        guard !term.isEmpty else { return 0 }
        var count = 0
        var search = text.startIndex..<text.endIndex
        while let range = text.range(of: term, range: search) {
            count += 1
            search = range.upperBound..<text.endIndex
        }
        return count
    }

    // MARK: - Output

    private static func displayWidth(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E7F ? 2 : 1) }
    }

    private static func padded(_ text: String, _ width: Int) -> String {
        text + String(repeating: " ", count: max(0, width - displayWidth(text)))
    }

    private static func tableHeader() -> String {
        padded("用例", 14) + padded("引擎", 7) + padded("窗口数", 7) + padded("音频s", 8)
            + padded("CER", 16) + padded("术语命中", 11) + "请求s"
    }

    private static func row(_ id: String, _ result: EngineResult, dryRun: Bool) -> String {
        let cerText: String
        if dryRun { cerText = "（dry）" }
        else if let cer = result.cer, let edits = result.edits {
            cerText = String(format: "%.2f%% (%d字)", cer * 100, edits)
        } else { cerText = "失败" }
        let termsText = result.termTotal > 0 ? "\(result.termHits)/\(result.termTotal)" : "—"
        return padded(id, 14) + padded(result.engine, 7) + padded("\(result.windows)", 7)
            + padded(String(format: "%.1f", result.audioSeconds), 8)
            + padded(cerText, 16) + padded(termsText, 11)
            + (dryRun ? "" : String(format: "%.2f", result.requestSeconds))
    }

    private static func printSummary(_ reports: [CaseReport], engines: [Engine], dryRun: Bool) {
        print("汇总：")
        for engine in engines {
            let results = reports.flatMap(\.engines).filter { $0.engine == engine.rawValue && $0.failedWindows == 0 }
            let windowCount = results.reduce(0) { $0 + $1.windows }
            let audioSeconds = results.reduce(0.0) { $0 + $1.audioSeconds }
            let requestSeconds = results.reduce(0.0) { $0 + $1.requestSeconds }
            if dryRun {
                print("  \(padded(engine.rawValue, 6)) 窗口 \(windowCount) 个 / \(String(format: "%.1f", audioSeconds)) 秒音频（dry-run 未计分）")
                continue
            }
            let referenceCount = results.reduce(0) { $0 + $1.referenceCharacters }
            let edits = results.reduce(0) { $0 + ($1.edits ?? 0) }
            let termHits = results.reduce(0) { $0 + $1.termHits }
            let termTotal = results.reduce(0) { $0 + $1.termTotal }
            let cerText = referenceCount > 0 ? String(format: "%.2f%%", Double(edits) / Double(referenceCount) * 100) : "—"
            let termText = termTotal > 0 ? String(format: "%.1f%% (%d/%d)", Double(termHits) / Double(termTotal) * 100, termHits, termTotal) : "—"
            let avg = windowCount > 0 ? requestSeconds / Double(windowCount) : 0
            print("  \(padded(engine.rawValue, 6)) 窗口 \(windowCount) 个 · 加权 CER \(cerText) · 术语命中 \(termText) · 平均请求 \(String(format: "%.2f", avg))s")
        }
        let failed = reports.flatMap(\.engines).reduce(0) { $0 + $1.failedWindows }
        if failed > 0 { print("  失败窗口：\(failed)（失败用例不计入汇总）") }
    }
}
