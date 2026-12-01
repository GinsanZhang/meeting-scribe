import SwiftUI
import MeetingScribeCore

struct SpeechSnippetRow: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    var allowsAssociation = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var linking = false
    private var clipKey: SpeechClipKey { SpeechClipKey(utterance, in: meetingID) }

    private var selected: Bool {
        session.playingClip == clipKey
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Text(formatTime(utterance.start))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Button { linking = true } label: { Text(utterance.speaker.name + (session.voiceCandidates[utterance.id].map { " · 可能是\($0.contact.name)" } ?? ""))
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(speakerColor)
                    .background(speakerColor.opacity(0.1), in: Capsule()) }
                    .buttonStyle(.plain).disabled(!allowsAssociation).accessibilityLabel("关联说话人：\(utterance.speaker.name)")
                Spacer(minLength: 8)
                player
            }
            Text(utterance.text)
                .font(.system(size: 14))
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(selected ? Color.teal.opacity(0.065) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .task(id: clipKey) { await session.loadWaveform(utterance, in: meetingID) }
        .sheet(isPresented: $linking) { SpeakerLinkSheet(session: session, utterance: utterance, meetingID: meetingID) }
        .contextMenu {
            if allowsAssociation {
                Button("关联说话人") { linking = true }
                if session.record?.id == meetingID { Button("围绕这段提问") { session.questionUtteranceID = utterance.id } }
            }
        }
    }

    private var player: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: reduceMotion || !selected)) { _ in
            let duration = max(0.01, utterance.end - utterance.start)
            let progress = selected ? min(1, session.playbackTime / duration) : 0
            HStack(spacing: 7) {
                Button { session.togglePlayback(utterance, in: meetingID) } label: {
                    Image(systemName: selected && session.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 20))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(selected && session.isPlaying ? "暂停这段语音" : "播放这段语音")
                .disabled(session.isAudioUnavailable(clipKey))
                if session.isAudioUnavailable(clipKey) {
                    Text("音频不可用").font(.caption)
                    if !session.removedAudioMeetings.contains(meetingID) {
                        Button("重试读取") { Task { await session.retryAudio(utterance, in: meetingID) } }.font(.caption)
                    }
                } else if let peaks = session.waveforms[clipKey] {
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(peaks.indices, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Double(index) / Double(peaks.count) < progress ? Color.teal : Color.gray.opacity(0.45))
                                .frame(width: 2, height: CGFloat(max(0.08, min(1, peaks[index]))) * 22)
                        }
                    }
                    .frame(height: 24)
                    .accessibilityHidden(true)
                } else {
                    ProgressView().controlSize(.mini)
                }
                Text(selected ? String(format: "%.1f / %.1fs", session.playbackTime, duration) : String(format: "%.1fs", duration))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.gray.opacity(0.07), in: Capsule())
        }
    }

    private var speakerColor: Color {
        switch utterance.speaker.id {
        case "you": .teal
        case "remote": .blue
        case "unknown": .secondary
        default: [.teal, .blue, .orange, .purple, .pink][utterance.speaker.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5]
        }
    }
}

private struct TranscriptBottom: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct TranscriptPane: View {
    @ObservedObject var session: MeetingSession
    let record: MeetingRecord
    var autoFollow = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var followingLatest = true

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(record.utterances) { utterance in
                            SpeechSnippetRow(session: session, utterance: utterance, meetingID: record.id)
                            Divider().padding(.horizontal, 12)
                        }
                        Color.clear.frame(height: 1).id("latest").background {
                            GeometryReader { geometry in
                                Color.clear.preference(key: TranscriptBottom.self, value: geometry.frame(in: .named(record.id)).maxY)
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .coordinateSpace(name: record.id)
                .onPreferenceChange(TranscriptBottom.self) { value in followingLatest = value <= viewport.size.height + 36 }
                .onChange(of: record.utterances.last) { _, _ in
                    if autoFollow && followingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if autoFollow && !followingLatest {
                        Button("回到最新", systemImage: "arrow.down") {
                            followingLatest = true
                            if reduceMotion { scroll.scrollTo("latest", anchor: .bottom) }
                            else { withAnimation { scroll.scrollTo("latest", anchor: .bottom) } }
                        }
                        .buttonStyle(.bordered).padding(12)
                    }
                }
            }
        }
    }
}
