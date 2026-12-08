import SwiftUI
import MeetingScribeCore

@MainActor final class AudioLevelState: ObservableObject {
    @Published var levels: [MeetingScribeCore.AudioSource: Float] = [:]
}

struct AudioLevelStrip: View {
    @ObservedObject var state: AudioLevelState
    var showSystem = true
    var body: some View {
        HStack(spacing: 18) {
            meter(.microphone, title: "麦克风")
            if showSystem { meter(.system, title: "系统声音") }
        }
    }
    private func meter(_ source: MeetingScribeCore.AudioSource, title: String) -> some View {
        let rms = Double(state.levels[source] ?? 0)
        let decibels = max(-60, min(0, 20 * log10(max(0.000_001, rms))))
        return HStack(spacing: 7) {
            Image(systemName: source == .microphone ? "mic" : "speaker.wave.2")
            Text(title)
            ProgressView(value: (decibels + 60) / 60).tint(.teal).frame(maxWidth: 100)
                .accessibilityLabel("\(title)输入电平").accessibilityValue("\(Int(decibels)) 分贝")
        }.font(.caption).foregroundStyle(.secondary)
    }
}
