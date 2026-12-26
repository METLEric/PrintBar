import AppKit
import PrintBarCore
import SwiftUI

/// The menu bar item and the rounded panel that opens beneath it.
@MainActor
final class StatusItemController: NSObject, NSWindowDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private(set) var panel: NSPanel?
    private let monitor: Monitor
    private let openSettings: () -> Void
    private var outsideClicks: Any?
    private var closedAt = Date.distantPast
    private var topCenter = NSPoint.zero

    init(monitor: Monitor, openSettings: @escaping () -> Void) {
        self.monitor = monitor
        self.openSettings = openSettings
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: .leftMouseDown)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        refresh()
    }

    /// Draws the menu bar item, and again whenever anything it used changes.
    private func refresh() {
        withObservationTracking {
            let summary = monitor.summary
            let (symbol, label) = switch monitor.status {
            case .signedOut: ("person.crop.circle.badge.exclamationmark", "PrintBar, signed out")
            case .retrying: ("wifi.exclamationmark", "PrintBar, reconnecting")
            case .connecting, .connected:
                summary.needsAttention ? ("exclamationmark.triangle.fill", "PrintBar, a printer needs attention")
                    : ("printer", "PrintBar")
            }
            let text = monitor.status == .connected ? summary.text : nil
            item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.button?.title = text.map { " " + $0 } ?? ""
            item.button?.setAccessibilityLabel([label, text].compactMap { $0 }.joined(separator: ", "))
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    @objc func toggle() {
        // The click that closes the panel can also arrive here as a click on the item.
        if panel != nil { close() } else if Date().timeIntervalSince(closedAt) > 0.25 { open() }
    }

    private func open() {
        guard let anchor = item.button?.window?.frame else { return }
        let root = PanelView(monitor: monitor, openSettings: { [weak self] in
            self?.close()
            self?.openSettings()
        }).modifier(PanelShape())
        let host = NSHostingController(rootView: root)
        host.sizingOptions = .preferredContentSize
        let panel = MenuPanel(content: host)
        panel.onCancel = { [weak self] in self?.close() }
        panel.delegate = self
        self.panel = panel
        topCenter = NSPoint(x: anchor.midX, y: anchor.minY - 5)
        panel.setContentSize(host.view.fittingSize)
        place()
        panel.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        closedAt = Date()
        outsideClicks.map(NSEvent.removeMonitor)
        outsideClicks = nil
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentViewController = nil
        item.button?.highlight(false)
    }

    /// Keeps the panel hanging from the menu bar, and on screen, as its content grows or shrinks.
    private func place() {
        guard let panel else { return }
        var origin = NSPoint(x: topCenter.x - panel.frame.width / 2, y: topCenter.y - panel.frame.height)
        let screen = NSScreen.screens.first { $0.frame.contains(topCenter) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            origin.x = min(max(origin.x, area.minX + 8), area.maxX - panel.frame.width - 8)
        }
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        panel.invalidateShadow()
    }

    func windowDidResize(_ notification: Notification) { place() }
    func windowDidResignKey(_ notification: Notification) { close() }
}

final class MenuPanel: NSPanel {
    var onCancel: (() -> Void)?

    convenience init(content: NSViewController) {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentViewController = content
        // A menu bar app is rarely the active app, and must still be able to show its panel.
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Rounded corners and the system's own menu bar material.
struct PanelShape: ViewModifier {
    static let radius: CGFloat = 20
    private let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            // Untinted, this is the same glass macOS draws menus with, so it follows light and dark
            // mode and Reduce Transparency. It goes behind the content, which would otherwise lose
            // its colors.
            content.clipShape(shape).background { Color.clear.glassEffect(.regular, in: shape) }
        } else {
            content.background(.regularMaterial, in: shape).clipShape(shape)
                .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        }
    }
}
