import AVFoundation
import AudioToolbox
import CoreMedia
import ScreenCaptureKit
import MeetingScribeCore

/// Owns OS resources on the main actor; callbacks only retain per-session sinks.
@MainActor
final class NativeAudioCapture: NSObject, AudioCapturing, SCStreamDelegate {
    private var engine: AVAudioEngine?
    private var stream: SCStream?
    private var sink: NativeAudioSink?
    private var continuation: AsyncThrowingStream<AudioPacket, Error>.Continuation?
    private var eventContinuation: AsyncStream<CaptureSourceEvent>.Continuation?
    private var generation: UUID?
    private var hasTap = false
    private let includeSystemAudio: Bool
    private var useEchoCancellation = false
    private var microphoneChangeObserver: NSObjectProtocol?
    private var microphoneUID: String?

    init(includeSystemAudio: Bool = true, microphoneUID: String? = nil) {
        self.includeSystemAudio = includeSystemAudio
        self.microphoneUID = microphoneUID
    }

    func selectMicrophone(_ uid: String?) { microphoneUID = uid }
    func recordingOrigin() async -> Date? { sink?.startedAt }

    func sourceEvents() async -> AsyncStream<CaptureSourceEvent> {
        let (events, continuation) = AsyncStream<CaptureSourceEvent>.makeStream()
        eventContinuation = continuation
        return events
    }

    func start(mode: MeetingScribeCore.MeetingMode) async throws -> AsyncThrowingStream<AudioPacket, Error> {
        guard generation == nil else { throw WorkspaceError.invalidTransition }
        let generation = UUID()
        self.generation = generation
        let (output, continuation) = AsyncThrowingStream<AudioPacket, Error>.makeStream()
        self.continuation = continuation
        do {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError.microphoneUnavailable }
            try checkGeneration(generation)
            let content: SCShareableContent?
            if mode == .online && includeSystemAudio {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try checkGeneration(generation)
            } else {
                content = nil
            }
            let sink = NativeAudioSink(continuation: continuation, events: eventContinuation)
            self.sink = sink
            useEchoCancellation = mode == .online && includeSystemAudio
            try startMicrophone(sink)
            if let content { try await startSystem(content, sink: sink, generation: generation) }
            return output
        } catch {
            await stop()
            throw error
        }
    }

    func stop() async {
        generation = nil
        stopMicrophone()
        let current = stream
        stream = nil
        try? await current?.stopCapture()
        sink = nil
        continuation?.finish()
        continuation = nil
        eventContinuation?.finish()
        eventContinuation = nil
    }

    func retrySource(_ source: MeetingScribeCore.AudioSource) async throws {
        guard let generation, let sink else { throw WorkspaceError.invalidTransition }
        switch source {
        case .microphone:
            stopMicrophone()
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError.microphoneUnavailable }
            try checkGeneration(generation)
            try startMicrophone(sink)
        case .system:
            guard includeSystemAudio else { throw WorkspaceError.invalidTransition }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            try checkGeneration(generation)
            let old = stream
            stream = nil
            try? await old?.stopCapture()
            try await startSystem(content, sink: sink, generation: generation)
        }
        sink.resume(source)
    }

    private func startMicrophone(_ sink: NativeAudioSink) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        if let microphoneUID {
            guard var device = AudioInputDevices.available().first(where: { $0.id == microphoneUID })?.hardwareID,
                  let unit = input.audioUnit,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout.size(ofValue: device))) == noErr else { throw CaptureError.microphoneUnavailable }
        }
        // Cancel speaker playback leaking into the microphone while keeping
        // other applications' audio attenuation at the minimum supported level.
        if useEchoCancellation {
            do {
                try input.setVoiceProcessingEnabled(true)
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                        enableAdvancedDucking: false, duckingLevel: .min)
            } catch {
                throw NativeCaptureFailure(message: "无法启用麦克风回声消除，请检查音频设备后重试。")
            }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CaptureError.microphoneUnavailable }
        let converter = NativePCMConverter()
        // AVAudioNodeTapBlock lacks @Sendable in this SDK. Explicitly prevent the
        // closure from inheriting MainActor: AVFAudio invokes it on its audio queue.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, _ in
            if let samples = converter.samples(from: buffer) { sink.emit(samples, source: .microphone) }
            else { sink.interrupt(.microphone, error: CaptureError.converterUnavailable) }
        }
        hasTap = true
        engine.prepare()
        try engine.start()
        let id = ObjectIdentifier(engine)
        microphoneChangeObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation != nil, self.engine.map(ObjectIdentifier.init) == id else { return }
                sink.interrupt(.microphone, error: NativeCaptureFailure(message: "麦克风设备或格式发生变化，请检查设备后重试。"))
            }
        }
    }

    private func stopMicrophone() {
        if let microphoneChangeObserver { NotificationCenter.default.removeObserver(microphoneChangeObserver) }
        microphoneChangeObserver = nil
        engine?.stop()
        if hasTap { engine?.inputNode.removeTap(onBus: 0); hasTap = false }
        engine = nil
    }

    private func startSystem(_ content: SCShareableContent, sink: NativeAudioSink, generation: UUID) async throws {
        guard let display = content.displays.first else { throw CaptureError.noDisplay }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        self.stream = stream
        do {
            try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: DispatchQueue(label: "meeting-scribe.native-system-audio"))
            try await stream.startCapture()
            try checkGeneration(generation)
        } catch {
            if self.stream === stream { self.stream = nil }
            try? await stream.stopCapture()
            throw error
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        let id = ObjectIdentifier(stream)
        Task { @MainActor [weak self] in
            guard let self, generation != nil, self.stream.map(ObjectIdentifier.init) == id else { return }
            self.stream = nil
            sink?.interrupt(.system, error: NativeCaptureFailure(message: message))
        }
    }

    private func checkGeneration(_ expected: UUID) throws {
        guard generation == expected else { throw CancellationError() }
    }
}

private struct NativeCaptureFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Mutable conversion state is protected by the lock; PCM buffers never leave a callback.
private final class NativePCMConverter: @unchecked Sendable {
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private let output = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!

    func samples(from buffer: AVAudioPCMBuffer) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        if inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: output)
            inputFormat = buffer.format
        }
        guard let converter, buffer.format.sampleRate > 0 else { return nil }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate)) + 32
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        let input = NativeConversionInput(buffer)
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in input.next(status) }
        guard error == nil, result.frameLength > 0, let channel = result.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(result.frameLength)))
    }
}

private final class NativeConversionInput: @unchecked Sendable {
    private let buffer: AVAudioPCMBuffer
    private let lock = NSLock()
    private var supplied = false
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard !supplied else { status.pointee = .noDataNow; return nil }
        supplied = true
        status.pointee = .haveData
        return buffer
    }
}

/// Both source clocks share a session origin and retain independent sample positions.
private final class NativeAudioSink: NSObject, SCStreamOutput, @unchecked Sendable {
    private let lock = NSLock()
    let startedAt = Date()
    private let origin = ProcessInfo.processInfo.systemUptime
    private var positions: [MeetingScribeCore.AudioSource: TimeInterval] = [:]
    private let continuation: AsyncThrowingStream<AudioPacket, Error>.Continuation
    private let systemConverter = NativePCMConverter()
    private let events: AsyncStream<CaptureSourceEvent>.Continuation?
    private var blockedSources: Set<MeetingScribeCore.AudioSource> = []

    init(continuation: AsyncThrowingStream<AudioPacket, Error>.Continuation, events: AsyncStream<CaptureSourceEvent>.Continuation?) {
        self.continuation = continuation; self.events = events
    }

    func interrupt(_ source: MeetingScribeCore.AudioSource, error: Error) {
        lock.lock()
        let inserted = blockedSources.insert(source).inserted
        lock.unlock()
        if inserted { events?.yield(.interrupted(source: source, at: max(0, ProcessInfo.processInfo.systemUptime - origin), message: error.localizedDescription)) }
    }

    func resume(_ source: MeetingScribeCore.AudioSource) {
        lock.lock()
        let removed = blockedSources.remove(source)
        lock.unlock()
        if removed != nil { events?.yield(.resumed(source: source, at: max(0, ProcessInfo.processInfo.systemUptime - origin))) }
    }

    func emit(_ samples: [Float], source: MeetingScribeCore.AudioSource) {
        let duration = Double(samples.count) / 16_000
        lock.lock()
        guard !blockedSources.contains(source) else { lock.unlock(); return }
        let observedStart = max(0, ProcessInfo.processInfo.systemUptime - origin - duration)
        let previousEnd = positions[source]
        // Preserve real pauses while tolerating normal callback scheduling jitter.
        let start = previousEnd.map { observedStart > $0 + 0.25 ? observedStart : $0 } ?? observedStart
        positions[source] = start + duration
        continuation.yield(AudioPacket(samples: samples, source: source, start: start))
        lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio, CMSampleBufferIsValid(sampleBuffer),
              let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd) else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0, frames <= Int(Int32.max),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        guard status == noErr, let samples = systemConverter.samples(from: buffer) else { interrupt(.system, error: CaptureError.converterUnavailable); return }
        emit(samples, source: .system)
    }
}
