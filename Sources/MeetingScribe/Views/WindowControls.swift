import AppKit
import SwiftUI

struct WindowControls: NSViewRepresentable {
    func makeNSView(context: Context) -> ControlsView { ControlsView() }
    func updateNSView(_ nsView: ControlsView, context: Context) {}

    final class ControlsView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            let colors: [NSColor] = [
                NSColor(red: 1, green: 0.37, blue: 0.34, alpha: 1),
                NSColor(red: 1, green: 0.74, blue: 0.18, alpha: 1),
                NSColor(red: 0.16, green: 0.79, blue: 0.26, alpha: 1)
            ]
            for (index, label) in ["关闭窗口", "最小化窗口", "切换全屏"].enumerated() {
                let button = NSButton(frame: NSRect(x: index * 20, y: 4, width: 12, height: 12))
                button.title = ""
                button.isBordered = false
                button.wantsLayer = true
                button.layer?.backgroundColor = colors[index].cgColor
                button.layer?.cornerRadius = 6
                button.target = self
                button.action = #selector(activate(_:))
                button.tag = index
                button.setAccessibilityLabel(label)
                button.toolTip = label
                addSubview(button)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(kind)?.isHidden = true
            }
            window?.isMovableByWindowBackground = true
        }

        @objc private func activate(_ sender: NSButton) {
            switch sender.tag {
            case 0: window?.performClose(sender)
            case 1: window?.miniaturize(sender)
            default: window?.toggleFullScreen(sender)
            }
        }
    }
}
