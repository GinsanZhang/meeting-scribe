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
            if Bundle.main.url(forResource: "secretary", withExtension: "png") != nil {
                return .main
            }
            if let resourceURL = Bundle.main.resourceURL,
               let url = FileManager.default
                .enumerator(at: resourceURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?
                .compactMap({ $0 as? URL })
                .first(where: { $0.pathExtension == "bundle" && FileManager.default.fileExists(atPath: $0.appendingPathComponent("secretary.png").path) }),
               let bundle = Bundle(url: url) {
                return bundle
            }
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
            Image(systemName: "waveform").resizable().scaledToFit().foregroundStyle(MeetingTheme.teal)
        }
    }
}

struct SecretaryCompanion: View {
    let activity: SecretaryActivity
    var eventID: UUID? = nil
    var width: CGFloat = 128
    var height: CGFloat = 94
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date()

    var body: some View {
        // Idle companions stay static: a continuously running 30 fps timeline on
        // the history review sidebar and preparation screen made those tabs lag.
        let animating = !reduceMotion && activity != .resting
        TimelineView(.animation(minimumInterval: activity == .organizing || activity == .listening ? 1.0 / 30 : 1.0 / 15, paused: !animating)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(began))
            let fraction = activity == .organizing
                ? elapsed.truncatingRemainder(dividingBy: activity.duration) / activity.duration
                : min(1, elapsed / activity.duration)
            let pulse = animating ? sin(.pi * fraction) : 0
            let breath = animating ? sin(elapsed * .pi * 2 / 3.2) : 0
            ZStack(alignment: .topTrailing) {
                Ellipse()
                    .fill(MeetingTheme.teal.opacity(0.11))
                    .frame(width: width * 0.68, height: 10)
                    .blur(radius: 5)
                    .offset(x: -width * 0.14, y: height * 0.78)
                SecretaryImage()
                    .frame(width: width * 0.86, height: height * 0.86)
                    .overlay {
                        let cycle = elapsed.truncatingRemainder(dividingBy: 3.2)
                        let blinking = animating && (
                            activity == .listening && cycle > 1.48 && cycle < 1.65
                            || (activity == .organizing || activity == .ready) && fraction > 0.52 && fraction < 0.67
                        )
                        if blinking {
                            ClosedSecretaryEyes()
                                .frame(width: width * 0.86, height: height * 0.86)
                        }
                    }
                    .scaleEffect(x: 1 + 0.012 * breath, y: 1 + 0.018 * breath)
                    .rotationEffect(.degrees(activity == .noticing ? -6 * pulse : activity == .organizing || activity == .ready ? 4 * sin(2 * .pi * fraction) : 0))
                    .offset(y: activity == .listening || activity == .resting ? -2.5 * breath : -3.5 * pulse)
                activityAccent(pulse: pulse, breath: breath, fraction: fraction)
                    .offset(x: 2, y: 2)
            }
        }
        .frame(width: width, height: height)
        .accessibilityLabel("小秘书")
        .accessibilityValue(activity == .listening ? "正在聆听" : activity == .organizing ? "正在整理" : activity == .noticing ? "发现问题" : activity == .ready ? "答案已就绪" : "准备回顾")
        .onChange(of: eventID) { _, _ in began = Date() }
        .onChange(of: activity) { _, _ in began = Date() }
    }

    @ViewBuilder
    private func activityAccent(pulse: Double, breath: Double, fraction: Double) -> some View {
        switch activity {
        case .resting:
            EmptyView()
        case .listening:
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(MeetingTheme.apricot.opacity(0.75))
                        .frame(width: 2.2, height: index == 1 ? 11 : 7)
                        .rotationEffect(.degrees(Double(index - 1) * 18 - 18))
                }
            }
            .opacity(reduceMotion ? 0.85 : 0.45 + 0.45 * abs(breath))
        case .organizing:
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 1).fill(MeetingTheme.teal).frame(width: 14, height: 2.2)
                RoundedRectangle(cornerRadius: 1).fill(MeetingTheme.teal.opacity(0.75)).frame(width: 10, height: 2.2)
                RoundedRectangle(cornerRadius: 1).fill(MeetingTheme.teal.opacity(0.55)).frame(width: 12, height: 2.2)
            }
            .padding(5)
            .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(MeetingTheme.teal.opacity(0.22), lineWidth: 1))
            .opacity(reduceMotion ? 1 : 0.45 + 0.55 * pulse)
            .offset(x: reduceMotion ? 0 : 9 * (1 - fraction), y: reduceMotion ? 0 : -5 * pulse)
        case .noticing:
            Image(systemName: fraction < 0.35 ? "sparkles" : fraction < 0.7 ? "questionmark" : "lightbulb")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(MeetingTheme.apricot)
                .frame(width: 22, height: 22)
                .background(MeetingTheme.apricotTint, in: Circle())
                .overlay(Circle().stroke(MeetingTheme.apricot.opacity(0.28), lineWidth: 1))
                .opacity(reduceMotion ? 1 : 0.45 + 0.55 * pulse)
                .scaleEffect(reduceMotion ? 1 : 0.8 + 0.2 * pulse)
        case .ready:
            Image(systemName: fraction < 0.35 ? "link" : fraction < 0.7 ? "ellipsis.bubble" : "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(MeetingTheme.teal, in: Circle())
                .opacity(reduceMotion ? 1 : 0.5 + 0.5 * pulse)
        }
    }
}

/// Eye positions use the original 1536 × 1024 transparent character canvas.
private struct ClosedSecretaryEyes: View {
    var body: some View {
        Canvas { context, size in
            let imageWidth = min(size.width, size.height * 1.5)
            let imageHeight = imageWidth / 1.5
            let origin = CGPoint(x: (size.width - imageWidth) / 2,
                                 y: (size.height - imageHeight) / 2)
            for point in [CGPoint(x: 0.532, y: 0.474), CGPoint(x: 0.637, y: 0.424)] {
                let center = CGPoint(x: origin.x + point.x * imageWidth,
                                     y: origin.y + point.y * imageHeight)
                let cover = CGRect(x: center.x - imageWidth * 0.024,
                                   y: center.y - imageHeight * 0.043,
                                   width: imageWidth * 0.048, height: imageHeight * 0.086)
                context.fill(Path(ellipseIn: cover), with: .linearGradient(
                    Gradient(colors: [Color(red: 0.98, green: 0.92, blue: 0.86),
                                      Color(red: 0.96, green: 0.88, blue: 0.79)]),
                    startPoint: CGPoint(x: cover.minX, y: cover.minY),
                    endPoint: CGPoint(x: cover.maxX, y: cover.maxY)))
                var eyelid = Path()
                eyelid.move(to: CGPoint(x: center.x - imageWidth * 0.013, y: center.y))
                eyelid.addQuadCurve(to: CGPoint(x: center.x + imageWidth * 0.013, y: center.y),
                                   control: CGPoint(x: center.x, y: center.y - imageHeight * 0.018))
                context.stroke(eyelid, with: .color(Color(red: 0.30, green: 0.18, blue: 0.12)),
                               style: StrokeStyle(lineWidth: max(0.6, imageWidth * 0.003), lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
