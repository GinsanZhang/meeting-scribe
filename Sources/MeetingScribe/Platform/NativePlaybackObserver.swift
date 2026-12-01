import AVFoundation

/// Retains only a main-actor callback; late events are checked against the playback request by the owner.
final class NativePlaybackObserver: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let finished: @MainActor @Sendable (Bool) -> Void
    init(finished: @escaping @MainActor @Sendable (Bool) -> Void) { self.finished = finished }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let callback = finished
        Task { @MainActor in callback(flag) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let callback = finished
        Task { @MainActor in callback(false) }
    }
}
