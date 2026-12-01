import SwiftUI
import AppKit

enum SecretaryActivity: Equatable {
    case resting, listening, organizing, noticing, ready

    var duration: Double {
        switch self {
        case .organizing: 1.4
        case .noticing: 0.9
        case .ready: 1.2
        default: 3.2
        }
    }
}

enum AppResources {
    static let bundle: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app" {
            let url = Bundle.main.resourceURL?.appendingPathComponent("meeting-scribe_MeetingScribe.bundle")
            return url.flatMap(Bundle.init(url:)) ?? .main
        }
        return .module
    }()

    static let secretaryImage: NSImage? = {
        guard let url = bundle.url(forResource: "secretary", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()
}

struct SecretaryImage: View {
    var body: some View {
        if let image = AppResources.secretaryImage {
            Image(nsImage: image).resizable().renderingMode(.original).scaledToFit()
        } else {
            Image(systemName: "waveform").resizable().scaledToFit().foregroundStyle(.teal)
        }
    }
}

struct SecretaryCompanion: View {
    let activity: SecretaryActivity
    var eventID: UUID? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || activity == .resting)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(began))
            let fraction = min(1, elapsed / activity.duration)
            let pulse = reduceMotion ? 0 : sin(.pi * fraction)
            let breath = reduceMotion ? 0 : sin(elapsed * .pi * 2 / 3.2)
            ZStack(alignment: .topTrailing) {
                SecretaryImage()
                    .scaleEffect(activity == .listening ? 1.3 + 0.012 * breath : 1.3 + 0.02 * pulse)
                    .rotationEffect(.degrees(activity == .noticing ? -8 * pulse : activity == .organizing || activity == .ready ? 5 * sin(2 * .pi * fraction) : 0))
                    .offset(y: activity == .listening ? -3 * breath : -4 * pulse)
                if let icon = activityIcon {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color.teal)
                        .padding(8)
                        .background(Color.teal.opacity(0.08), in: Circle())
                        .opacity(reduceMotion ? 1 : 0.4 + 0.6 * pulse)
                        .padding(.top, 15)
                }
            }
        }
        .frame(width: 155, height: 112)
        .accessibilityLabel("小秘书")
        .accessibilityValue(activity == .listening ? "正在聆听" : activity == .organizing ? "正在整理" : activity == .noticing ? "发现问题" : activity == .ready ? "答案已就绪" : "准备回顾")
        .onChange(of: eventID) { _, _ in began = Date() }
        .onChange(of: activity) { _, _ in began = Date() }
    }

    private var activityIcon: String? {
        switch activity {
        case .organizing: "list.bullet"
        case .noticing: "questionmark.bubble"
        case .ready: "checkmark.bubble"
        default: nil
        }
    }
}
