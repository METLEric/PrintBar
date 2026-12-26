import PrintBarCore
import SwiftUI

@main
struct PrintBarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // The menu bar item is AppKit (StatusItemController). This scene supplies the standard
        // menus, which is what makes paste work in the sign-in fields.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…", action: delegate.showSettings).keyboardShortcut(",")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor.forLaunch()
    private var settings: NSWindow?
    private(set) var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.onEvent = { Notifier.post($0, $1) }
        Notifier.start()
        monitor.start()
        statusItem = StatusItemController(monitor: monitor, openSettings: showSettings)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [monitor] _ in MainActor.assumeIsolated { monitor.reconnect() } }
        if monitor.status == .signedOut { showSettings() }
    }

    // Reopening the app from Finder is how people look for a window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(monitor: monitor)))
            window.title = "PrintBar Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }
}

extension Monitor {
    static func forLaunch() -> Monitor {
        #if DEBUG
        // Development builds can talk to Tools/fake_cloud.py. Always this Mac, never another host.
        if let port = ProcessInfo.processInfo.environment["PRINTBAR_SIM_PORT"].flatMap(UInt16.init) {
            return Monitor(api: CloudAPI(base: URL(string: "http://127.0.0.1:\(port)")!),
                           endpoint: MQTTEndpoint(host: "127.0.0.1", port: port + 1, tls: false),
                           store: MemoryStore())
        }
        #endif
        return Monitor()
    }
}
