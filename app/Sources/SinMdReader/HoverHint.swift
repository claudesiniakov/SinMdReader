import AppKit
import SwiftUI

extension View {
    func hoverHint(_ title: String) -> some View {
        background(HoverHintAnchor(title: title).accessibilityHidden(true))
            .accessibilityHint(Text(title))
    }
}

private struct HoverHintAnchor: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> HoverHintView {
        let view = HoverHintView(frame: .zero)
        view.addTrackingArea(NSTrackingArea(rect: .zero,
                                           options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                           owner: view, userInfo: nil))
        view.hint = title
        return view
    }

    func updateNSView(_ view: HoverHintView, context: Context) {
        if view.hint != title {
            HoverHintPanel.shared.dismiss(from: view)
            view.hint = title
        }
    }

    static func dismantleNSView(_ view: HoverHintView, coordinator: ()) {
        HoverHintPanel.shared.dismiss(from: view)
    }
}

private final class HoverHintView: NSView {
    var hint = ""

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        HoverHintPanel.shared.schedule(from: self)
    }

    override func mouseExited(with event: NSEvent) {
        HoverHintPanel.shared.dismiss(from: self)
    }
}

@MainActor
private final class HoverHintPanel: NSObject {
    static let shared = HoverHintPanel(panel: NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                                      backing: .buffered, defer: true))

    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private weak var anchor: HoverHintView?
    private var pending: Task<Void, Never>?
    private var inputMonitor: Any?

    private init(panel: NSPanel) {
        self.panel = panel
        super.init()
        let background = NSVisualEffectView()
        background.material = .toolTip
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 6
        background.layer?.masksToBounds = true
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        background.addSubview(label)
        panel.contentView = background
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.isExcludedFromWindowsMenu = true
        NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
                                               name: NSWindow.didResignKeyNotification, object: nil)
    }

    func schedule(from view: HoverHintView) {
        guard !view.hint.isEmpty else { return }
        dismiss()
        anchor = view
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            self?.dismiss()
            return event
        }
        pending = Task { @MainActor [weak self, weak view] in
            do { try await Task.sleep(for: .milliseconds(180)) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            let pointer = NSEvent.mouseLocation
            guard NSApp.isActive, let view, anchor === view, let window = view.window, window.isVisible,
                  NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == window.windowNumber,
                  view.visibleRect.contains(view.convert(window.mouseLocationOutsideOfEventStream, from: nil)),
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? window.screen else {
                dismiss()
                return
            }
            show(view, in: window, on: screen)
        }
    }

    func dismiss(from view: HoverHintView? = nil) {
        if let view, anchor !== view { return }
        anchor = nil
        pending?.cancel()
        pending = nil
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        inputMonitor = nil
        if panel.isVisible || panel.parent != nil { panel.orderOut(nil) }
    }

    @objc private func windowResignedKey(_ notification: Notification) {
        dismiss()
    }

    private func show(_ view: HoverHintView, in window: NSWindow, on screen: NSScreen) {
        label.stringValue = view.hint
        let textSize = label.intrinsicContentSize
        let size = CGSize(width: ceil(textSize.width) + 16, height: ceil(textSize.height) + 10)
        let button = window.convertToScreen(view.convert(view.bounds, to: nil))
        let visible = screen.visibleFrame.insetBy(dx: 4, dy: 4)
        let x = max(visible.minX, min(button.midX - size.width / 2, visible.maxX - size.width))
        let below = button.minY - size.height - 5
        let y = below >= visible.minY ? below : min(button.maxY + 5, visible.maxY - size.height)

        panel.appearance = window.effectiveAppearance
        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: false)
        label.frame = CGRect(x: 8, y: 5, width: size.width - 16, height: size.height - 10)
        window.addChildWindow(panel, ordered: .above)
    }
}
