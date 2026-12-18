import SwiftUI
import MeetingScribeCore

struct SpeechSnippetRow: View {
    @ObservedObject var session: MeetingSession
    let utterance: Utterance
    let meetingID: UUID
    var assistantState: AssistantState?
    var allowsAssociation = true
    var isHighlighted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var drawer: WorkspaceDrawerController
    @State private var speakerHovered = false
    private var clipKey: SpeechClipKey { SpeechClipKey(utterance, in: meetingID) }

    private var selected: Bool {
        session.playingClip == clipKey
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(formatTime(utterance.start))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .leading)
                Button {
                    drawer.openSpeakerLink(utterance: utterance, meetingID: meetingID)
                } label: {
                    HStack(spacing: 7) {
                        SpeakerAvatarBadge(speaker: utterance.speaker, size: 22)
                        Text(utterance.speaker.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(speakerHovered && allowsAssociation ? Color.black.opacity(0.05) : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .onHover { speakerHovered = $0 }
                .disabled(!allowsAssociation)
                .accessibilityLabel("关联说话人：\(utterance.speaker.name)")
                Spacer(minLength: 8)
                WaveformPillPlayer(session: session, utterance: utterance, meetingID: meetingID)
            }

            Text(utterance.text)
                .font(.system(size: 14))
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 48)

            if isRecognizedQuestion {
                Label("已识别问题", systemImage: "questionmark.circle")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(MeetingTheme.tealTint, in: Capsule())
                    .overlay(Capsule().stroke(MeetingTheme.teal.opacity(0.18), lineWidth: 0.75))
                    .padding(.leading, 48)
                    .padding(.top, 2)
                    .accessibilityLabel("已识别问题：\(utterance.text)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(rowBorder, lineWidth: isHighlighted ? 1.5 : 1)
        }
        .task(id: clipKey) { await session.loadWaveform(utterance, in: meetingID) }
        .contextMenu {
            if allowsAssociation {
                Button("关联说话人") { drawer.openSpeakerLink(utterance: utterance, meetingID: meetingID) }
                if session.record?.id == meetingID { Button("围绕这段提问") { session.questionUtteranceID = utterance.id } }
            }
        }
    }

    private var rowBackground: Color {
        if selected { return MeetingTheme.tealTint.opacity(0.85) }
        if isHighlighted { return MeetingTheme.apricotTint.opacity(0.75) }
        return Color.white.opacity(0.62)
    }

    private var rowBorder: Color {
        if selected { return MeetingTheme.teal.opacity(0.28) }
        if isHighlighted { return MeetingTheme.apricot.opacity(0.45) }
        return MeetingTheme.cardBorder
    }

    private var isRecognizedQuestion: Bool {
        (assistantState ?? session.assistantState).assistance.contains {
            $0.kind == .question && $0.utteranceIDs.contains(utterance.id) && !$0.isDismissed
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
    var assistantState: AssistantState?
    var highlightedUtteranceID: UUID? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var followingLatest = true

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(record.utterances) { utterance in
                            SpeechSnippetRow(
                                session: session,
                                utterance: utterance,
                                meetingID: record.id,
                                assistantState: assistantState,
                                isHighlighted: highlightedUtteranceID == utterance.id
                            )
                            .id(utterance.id)
                        }
                        if session.record?.id == record.id {
                            ForEach(session.streamingDrafts) { draft in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(formatTime(draft.start))
                                            .font(.system(size: 12).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 40, alignment: .leading)
                                        Text(draft.source == .microphone ? "麦克风" : "系统音频")
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(MeetingTheme.tealTint, in: Capsule())
                                            .foregroundStyle(MeetingTheme.teal)
                                        Text("识别中 · 完成后可回听")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(draft.text)
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                        .padding(.leading, 48)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                            }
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
                .onChange(of: session.streamingDrafts) { _, _ in
                    if autoFollow && followingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: highlightedUtteranceID) { _, id in
                    guard let id else { return }
                    if reduceMotion { scroll.scrollTo(id, anchor: .center) }
                    else { withAnimation { scroll.scrollTo(id, anchor: .center) } }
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
