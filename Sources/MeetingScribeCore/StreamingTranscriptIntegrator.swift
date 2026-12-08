import Foundation

/// Maps stable results from a single provider connection onto the meeting time
/// axis. Each instance represents one source and one connection only.
public struct StreamingTranscriptIntegrator: Sendable {
    private let source: AudioSource
    private let streamStart: TimeInterval
    private let mode: MeetingMode
    private let namespace = UUID().uuidString
    private var previous: [Int: Utterance] = [:]

    public init(source: AudioSource, streamStart: TimeInterval, mode: MeetingMode) {
        self.source = source
        self.streamStart = streamStart
        self.mode = mode
    }

    public mutating func apply(_ sentences: [OnlineSpeakerStream.Sentence], to workspace: inout MeetingWorkspace) throws {
        guard streamStart.isFinite && streamStart >= 0 else { throw WorkspaceError.invalidUtterance }
        for sentence in sentences where sentence.isFinal {
            let text = sentence.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, sentence.end > sentence.start else { continue }
            let old = previous[sentence.id]
            let current = old.flatMap { prior in workspace.record.utterances.first { $0.id == prior.id } }
            let identity: SpeakerIdentity
            if mode == .online && source == .microphone { identity = .you }
            else if let number = sentence.speakerID {
                identity = SpeakerIdentity(id: "stream-\(namespace)-\(number)", name: "说话人 \(number + 1)")
            } else { identity = .unknown }
            var updated = Utterance(id: old?.id ?? UUID(), text: text,
                start: streamStart + sentence.start, end: streamStart + sentence.end, source: source, speaker: identity)
            let generated = updated
            if let current, let old {
                if current.speaker != old.speaker { updated.speaker = current.speaker }
                if current.text != old.text { updated.text = current.text }
                updated.originalSpeaker = current.originalSpeaker
            }
            if current != updated { try workspace.append(updated) }
            previous[sentence.id] = generated
        }
    }
}
