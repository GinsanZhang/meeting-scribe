import SwiftUI

struct AudioInputPicker: View {
    @ObservedObject var session: MeetingSession
    var body: some View {
        HStack {
            Picker("麦克风", selection: $session.microphoneUID) {
                Text(session.defaultInputName).tag("")
                ForEach(session.availableInputs) { device in Text(device.name).tag(device.id) }
                if !session.microphoneUID.isEmpty, !session.availableInputs.contains(where: { $0.id == session.microphoneUID }) {
                    Text("已选设备当前不可用").tag(session.microphoneUID)
                }
            }
            Button("刷新设备", systemImage: "arrow.clockwise") { session.refreshAudioInputs() }.labelStyle(.iconOnly).buttonStyle(.plain).help("刷新可用麦克风")
        }.disabled(session.isPreparing || session.isTestingAudio)
    }
}
