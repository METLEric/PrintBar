import PrintBarCore
import UserNotifications

enum Notifier {
    static let enabledKey = "notificationsEnabled"
    // Notifications need a real app bundle; a bare development binary has none.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }
    private static let presenter = Presenter()

    static func start() {
        UserDefaults.standard.register(defaults: [enabledKey: true])
        center?.delegate = presenter
    }

    static func requestPermission() async -> Bool {
        (try? await center?.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isDenied() async -> Bool {
        await center?.notificationSettings().authorizationStatus == .denied
    }

    static func post(_ event: Printer.Event, _ printer: Printer) {
        guard UserDefaults.standard.bool(forKey: enabledKey) else { return }
        let content = UNMutableNotificationContent()
        content.title = switch event {
        case .finished: "\(printer.info.name) finished"
        case .failed: "\(printer.info.name): print failed"
        case .paused: "\(printer.info.name) is paused"
        }
        content.body = [printer.report.jobName, event == .paused ? printer.report.operation : nil, printer.report.alert]
            .compactMap { $0 }.joined(separator: "\n")
        content.sound = .default
        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
            async -> UNNotificationPresentationOptions { [.banner, .sound] }
    }
}
