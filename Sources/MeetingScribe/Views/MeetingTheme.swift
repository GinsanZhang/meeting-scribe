import SwiftUI
import MeetingScribeCore

enum MeetingTheme {
    static let graphite = Color(red: 0.114, green: 0.157, blue: 0.173)
    static let paper = Color(red: 0.980, green: 0.969, blue: 0.961)
    static let assistantSurface = Color(red: 0.988, green: 0.980, blue: 0.976)
    static let teal = Color(red: 0.027, green: 0.431, blue: 0.384)
    static let tealTint = Color(red: 0.910, green: 0.961, blue: 0.949)
    static let tealHighlight = Color(red: 0.835, green: 0.941, blue: 0.922)
    static let apricot = Color(red: 0.840, green: 0.480, blue: 0.145)
    static let apricotTint = Color(red: 0.992, green: 0.949, blue: 0.894)
    static let cardBackground = Color.white.opacity(0.92)
    static let cardBorder = Color.black.opacity(0.065)
    static let softNeutral = Color.black.opacity(0.04)

    static func speakerColor(for speaker: SpeakerIdentity) -> Color {
        switch speaker.id {
        case "you": return teal
        case "remote": return Color(red: 0.22, green: 0.48, blue: 0.78)
        case "unknown": return .secondary
        default:
            let palette: [Color] = [
                Color(red: 0.22, green: 0.48, blue: 0.78),
                Color(red: 0.85, green: 0.44, blue: 0.24),
                teal,
                Color(red: 0.56, green: 0.38, blue: 0.74),
                Color(red: 0.76, green: 0.34, blue: 0.48)
            ]
            let hash = speaker.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
            return palette[hash % palette.count]
        }
    }

    static func speakerShortLabel(for speaker: SpeakerIdentity) -> String {
        let trimmed = speaker.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("说话人") {
            let suffix = trimmed.replacingOccurrences(of: "说话人", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty { return String(suffix.prefix(2)) }
        }
        return trimmed.isEmpty ? "?" : String(trimmed.prefix(1))
    }
}

struct SpeakerAvatarBadge: View {
    let speaker: SpeakerIdentity
    var size: CGFloat = 22

    var body: some View {
        let color = MeetingTheme.speakerColor(for: speaker)
        let isUnknown = speaker.id == "unknown" || speaker.id.hasPrefix("speaker-")
        Text(MeetingTheme.speakerShortLabel(for: speaker))
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(isUnknown ? Color.primary.opacity(0.75) : color)
            .frame(width: size, height: size)
            .background(isUnknown ? MeetingTheme.apricotTint : color.opacity(0.14), in: Circle())
            .overlay(Circle().stroke(isUnknown ? MeetingTheme.apricot.opacity(0.22) : color.opacity(0.16), lineWidth: 0.75))
    }
}

/// LED-style segmented input meter used in meeting setup and live header pill.
struct SegmentedLevelMeter: View {
    let level: Float
    var barCount: Int = 14
    var height: CGFloat = 18
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 3

    private var normalized: Double {
        let db = max(-60, min(0, 20 * log10(max(0.000_001, Double(level)))))
        return (db + 60) / 60
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { index in
                let threshold = Double(index + 1) / Double(barCount)
                let active = normalized >= threshold * 0.88
                let centerWeight = 1.0 - abs(Double(index) - Double(barCount - 1) / 2.0) / Double(barCount)
                let barHeight = max(height * 0.28, height * CGFloat(0.45 + 0.55 * centerWeight))
                RoundedRectangle(cornerRadius: barWidth / 2)
                    .fill(active ? MeetingTheme.teal : Color.black.opacity(0.13))
                    .frame(width: barWidth, height: barHeight)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct StatusDotIndicator: View {
    var active: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.35, paused: !active || reduceMotion)) { context in
            let step = active && !reduceMotion ? Int(context.date.timeIntervalSinceReferenceDate * 2.5) % 3 : -1
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(MeetingTheme.teal.opacity(step == index ? 0.95 : 0.45 + Double(index) * 0.15))
                        .frame(width: 5, height: 5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct WaveformBarsView: View {
    let peaks: [Float]
    let progress: Double
    var maxHeight: CGFloat = 20
    var barWidth: CGFloat = 2
    var spacing: CGFloat = 2

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(peaks.indices, id: \.self) { index in
                let fraction = Double(index) / Double(max(1, peaks.count))
                RoundedRectangle(cornerRadius: barWidth / 2)
                    .fill(fraction < progress ? MeetingTheme.teal : Color.black.opacity(0.22))
                    .frame(width: barWidth, height: max(3, CGFloat(max(0.08, min(1, peaks[index]))) * maxHeight))
            }
        }
        .frame(height: maxHeight)
        .accessibilityHidden(true)
    }
}

struct WaveformPillPlayer: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    var wide: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clipKey: SpeechClipKey { SpeechClipKey(utterance, in: meetingID) }
    private var selected: Bool { session.playingClip == clipKey }

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.1, paused: !selected || !session.isPlaying)) { _ in
            let duration = max(0.01, utterance.end - utterance.start)
            let progress = selected ? min(1, session.playbackTime / duration) : 0
            HStack(spacing: 8) {
                Button { session.togglePlayback(utterance, in: meetingID) } label: {
                    Image(systemName: selected && session.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(selected ? .white : Color.primary.opacity(0.8))
                        .frame(width: 24, height: 24)
                        .background(selected ? MeetingTheme.teal : Color.black.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(selected && session.isPlaying ? "暂停这段语音" : "播放这段语音")
                .disabled(session.isAudioUnavailable(clipKey))

                if session.isAudioUnavailable(clipKey) {
                    Text("音频不可用").font(.caption2).foregroundStyle(.secondary)
                    if !session.removedAudioMeetings.contains(meetingID) {
                        Button("重试读取") { Task { await session.retryAudio(utterance, in: meetingID) } }
                            .font(.caption2)
                            .buttonStyle(.link)
                    }
                } else if let peaks = session.waveforms[clipKey] {
                    WaveformBarsView(
                        peaks: peaks,
                        progress: progress,
                        maxHeight: wide ? 24 : 18,
                        barWidth: wide ? 2.5 : 2,
                        spacing: wide ? 2.5 : 1.75
                    )
                    if wide { Spacer(minLength: 4) }
                } else {
                    HStack(spacing: 3) {
                        ProgressView().controlSize(.mini)
                        if wide { Spacer() }
                    }
                }

                Text(selected ? String(format: "%.1f / %.1fs", session.playbackTime, duration) : String(format: "%.1fs", duration))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(
                selected ? MeetingTheme.tealTint : Color.black.opacity(0.045),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(selected ? MeetingTheme.teal.opacity(0.24) : Color.black.opacity(0.05), lineWidth: 1)
            )
        }
    }
}
