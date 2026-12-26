import AppKit
import SwiftUI
import Testing
@testable import PrintBar

@MainActor @Suite struct PanelTests {
    /// Asks the window server, because AppKit reports a panel as visible even while it is hidden
    /// for belonging to an inactive app, which a menu bar app nearly always is.
    @Test func panelIsReallyOnScreenWhileTheAppIsInactive() async throws {
        _ = NSApplication.shared
        #expect(!NSApp.isActive)
        let panel = MenuPanel(content: NSHostingController(rootView: Text("PrintBar test").padding()))
        panel.setFrame(NSRect(x: 100, y: 100, width: 160, height: 50), display: true)
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }
        var onScreen = false
        for _ in 0..<40 where !onScreen {
            try await Task.sleep(for: .milliseconds(50))
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(panel.windowNumber)) as? [[String: Any]]
            onScreen = info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
        }
        #expect(onScreen)
    }
}
