import SwiftUI

@main
struct MeetingScribeApp: App {
    @StateObject private var session = MeetingSession()
    @NSApplicationDelegateAdaptor(MeetingScribeAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Meeting Scribe", id: "main") {
            ContentView(session: session)
                .background { AppLifecycleBinding(session: session, appDelegate: appDelegate) }
                .disabled(session.isPreparingToQuit)
        }
        .defaultSize(width: 1280, height: 820)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("退出 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Meeting Scribe")") {
                    appDelegate.requestTermination()
                }.keyboardShortcut("q").disabled(session.isPreparingToQuit)
            }
        }
    }
}

@MainActor
final class MeetingScribeAppDelegate: NSObject, NSApplicationDelegate {
    weak var session: MeetingSession?
    var reopenWindow: (() -> Void)?
    private var terminationTask: Task<Void, Never>?
    private var mayTerminate = false
    private var waitingForAppKitReply = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { reopenWindow?() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if mayTerminate { return .terminateNow }
        guard session != nil else { return .terminateNow }
        waitingForAppKitReply = true
        beginTermination(sender)
        return .terminateLater
    }

    func requestTermination() { beginTermination(.shared) }

    private func beginTermination(_ sender: NSApplication) {
        guard terminationTask == nil else { return }
        guard let session else { mayTerminate = true; sender.terminate(nil); return }
        terminationTask = Task { [weak self] in
            let saved = await session.prepareForTermination()
            guard let self else { return }
            if saved {
                finishTermination(sender)
                return
            }
            // A settings or export sheet can still own the key window when
            // preparation reports unsaved work. End those sheets before
            // presenting the decision alert; otherwise the alert may be
            // placed behind the sheet and leave the app looking frozen.
            dismissSheets(from: sender)
            sender.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "还有内容尚未保存"
            alert.informativeText = (session.terminationIssue ?? "请返回应用检查未保存的内容。") + "\n仍然退出会丢失未保存的修改。"
            alert.addButton(withTitle: "返回应用")
            alert.addButton(withTitle: "仍然退出")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                session.cancelTermination()
                terminationTask = nil
                if waitingForAppKitReply {
                    waitingForAppKitReply = false
                    sender.reply(toApplicationShouldTerminate: false)
                }
                reopenWindow?()
                sender.activate(ignoringOtherApps: true)
            } else {
                finishTermination(sender)
            }
        }
    }

    private func finishTermination(_ sender: NSApplication) {
        mayTerminate = true
        if waitingForAppKitReply {
            waitingForAppKitReply = false
            sender.reply(toApplicationShouldTerminate: true)
        } else {
            for sheet in sender.windows where sheet.sheetParent != nil {
                sheet.sheetParent?.endSheet(sheet)
                sheet.orderOut(nil)
            }
            sender.terminate(nil)
        }
    }

    private func dismissSheets(from sender: NSApplication) {
        for sheet in sender.windows where sheet.sheetParent != nil {
            sheet.sheetParent?.endSheet(sheet)
            sheet.orderOut(nil)
        }
    }
}

private struct AppLifecycleBinding: View {
    let session: MeetingSession
    let appDelegate: MeetingScribeAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.onAppear {
            appDelegate.session = session
            appDelegate.reopenWindow = { openWindow(id: "main") }
        }
    }
}
