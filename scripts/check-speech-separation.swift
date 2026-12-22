import Foundation
import CoreML
import MeetingScribeCore

// Local-only probe for the MossFormer2 Core ML separation model.
// Usage: check-speech-separation <model.mlpackage|model.mlmodelc> <mixture.wav> [output-directory]
// Reads a 16 kHz mono 16-bit PCM WAV, separates it, and optionally writes the two tracks.

@main struct SpeechSeparationCheck {
    static func main() async {
        do { try await run() }
        catch { FileHandle.standardError.write(Data("分离检查失败：\(error.localizedDescription)\n".utf8)); exit(EXIT_FAILURE) }
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(2)
    }

    static func readWAV(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        guard data.count > 44, data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8) else {
            fail("Input must be a 16-bit PCM WAV file")
        }
        var offset = 12
        var sampleRate: UInt32 = 0
        var channels: UInt16 = 0
        var bits: UInt16 = 0
        while offset + 8 <= data.count {
            let id = data[offset..<(offset + 4)]
            let size = data[offset + 4..<(offset + 8)].withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
            let body = offset + 8
            if id == Data("fmt ".utf8) {
                sampleRate = data[body + 4..<(body + 8)].withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
                channels = data[body + 2..<(body + 4)].withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
                bits = data[body + 14..<(body + 16)].withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
            } else if id == Data("data".utf8) {
                guard sampleRate == 16_000, channels == 1, bits == 16 else {
                    fail("Expected 16 kHz mono 16-bit WAV, got \(sampleRate) Hz / \(channels) ch / \(bits) bit")
                }
                let end = min(data.count, body + Int(size))
                let pcm = data[body..<end]
                var samples: [Float] = []
                samples.reserveCapacity(pcm.count / 2)
                var index = pcm.startIndex
                while index + 1 < pcm.endIndex {
                    let raw = Int16(bitPattern: UInt16(pcm[index]) | (UInt16(pcm[index + 1]) << 8))
                    samples.append(Float(raw) / 32_768)
                    index += 2
                }
                return samples
            }
            offset = body + Int(size) + (Int(size) % 2)
        }
        fail("WAV data chunk not found")
    }

    static func writeWAV(_ samples: [Float], to url: URL) throws {
        var data = Data()
        func u16(_ value: UInt16) { data.append(contentsOf: withUnsafeBytes(of: value.littleEndian) { Array($0) }) }
        func u32(_ value: UInt32) { data.append(contentsOf: withUnsafeBytes(of: value.littleEndian) { Array($0) }) }
        let byteCount = UInt32(samples.count * 2)
        data.append(Data("RIFF".utf8)); u32(36 + byteCount); data.append(Data("WAVE".utf8))
        data.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(16_000); u32(32_000); u16(2); u16(16)
        data.append(Data("data".utf8)); u32(byteCount)
        for sample in samples {
            let clipped = Int16(max(-1, min(1, sample)) * 32_767)
            u16(UInt16(bitPattern: clipped))
        }
        try data.write(to: url)
    }

    static func run() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else { fail("Usage: check-speech-separation <model.mlpackage|model.mlmodelc> <mixture.wav> [output-directory]") }
        let modelURL = URL(fileURLWithPath: arguments[1])
        let mixtureURL = URL(fileURLWithPath: arguments[2])
        let outputDirectory = arguments.count >= 4 ? URL(fileURLWithPath: arguments[3], isDirectory: true) : nil

        let samples = try readWAV(mixtureURL)
        guard !samples.isEmpty else { fail("Empty WAV") }
        let compiled: URL
        if modelURL.pathExtension == "mlmodelc" {
            compiled = modelURL
        } else {
            compiled = try await MLModel.compileModel(at: modelURL)
        }
        let separator = try MossFormer2Separator(compiledURL: compiled)
        let started = Date()
        let tracks = try await separator.separate(samples)
        let elapsed = Date().timeIntervalSince(started)
        let mixRMS = SpeechSeparationAnalysis.rms(samples)
        let firstRMS = SpeechSeparationAnalysis.rms(tracks[0])
        let secondRMS = SpeechSeparationAnalysis.rms(tracks[1])
        let overlap = SpeechSeparationAnalysis.overlap(in: tracks, mixture: samples)
        print(String(format: "samples=%d duration=%.2fs elapsed=%.2fs rtf=%.3f", samples.count, Double(samples.count) / 16_000, elapsed, elapsed / (Double(samples.count) / 16_000)))
        print(String(format: "rms mix=%.4f track0=%.4f track1=%.4f overlap=%@", mixRMS, firstRMS, secondRMS, overlap == nil ? "no" : "yes"))
        if let pitch0 = SpeechSeparationAnalysis.dominantPitch(tracks[0]), let pitch1 = SpeechSeparationAnalysis.dominantPitch(tracks[1]) {
            print(String(format: "pitch track0=%.0fHz track1=%.0fHz", pitch0, pitch1))
        }
        if let outputDirectory {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try writeWAV(tracks[0], to: outputDirectory.appendingPathComponent("track-0.wav"))
            try writeWAV(tracks[1], to: outputDirectory.appendingPathComponent("track-1.wav"))
            print("wrote \(outputDirectory.path)/track-{0,1}.wav")
        }
    }
}
