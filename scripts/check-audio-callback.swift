// Software-only AVFAudio concurrency compatibility check, not a microphone test.
// No input device is opened and no sound is played. This reproduces the SDK callback
// pattern used by NativeAudioCapture; it does not invoke the full recording adapter.
import AVFoundation
import Foundation

final class Receiver: @unchecked Sendable {
    private let lock = NSLock()
    private var received = 0
    func receive(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); received += Int(buffer.frameLength); lock.unlock()
        print("Synthetic tap received", buffer.frameLength, "frames"); fflush(stdout)
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return received }
}

final class RenderJob: @unchecked Sendable {
    let engine: AVAudioEngine
    let receiver: Receiver
    init(engine: AVAudioEngine, receiver: Receiver) { self.engine = engine; self.receiver = receiver }
    func run() throws {
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512)!
        for _ in 0..<24 { _ = try engine.renderOffline(512, to: buffer) }
    }
}

@main struct EngineProbe {
    @MainActor static func makeJob() throws -> RenderJob {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let source = AVAudioSourceNode { @Sendable _, _, frames, audio in
            for buffer in UnsafeMutableAudioBufferListPointer(audio) {
                buffer.mData!.assumingMemoryBound(to: Float.self).update(repeating: 0.1, count: Int(frames))
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        let receiver = Receiver()
        source.installTap(onBus: 0, bufferSize: 512, format: format) { @Sendable buffer, _ in receiver.receive(buffer) }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        return RenderJob(engine: engine, receiver: receiver)
    }
    static func main() async throws {
        let job = try makeJob()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue(label: "meeting-scribe.synthetic-render").async {
                do { try job.run(); continuation.resume() }
                catch { continuation.resume(throwing: error) }
            }
        }
        try await Task.sleep(for: .milliseconds(500))
        job.engine.stop()
        guard job.receiver.count > 0 else { fatalError("No callback received") }
        print("Software-only audio callback completed")
    }
}
