import Combine
import Foundation
import UserNotifications

extension Notification.Name {
    /// Posted whenever a long-running task starts or finishes, so the menu
    /// bar title can refresh immediately instead of on the next 1s tick.
    static let longRunningTasksChanged = Notification.Name("MacToolboxBar.longRunningTasksChanged")
}

/// Tracks user-initiated operations that can take seconds to minutes
/// (purge, uninstall-to-Trash, empty Trash, deep clean, speed test…).
/// While one runs, its label shows in the menu bar as `⏳ <label>`; on
/// completion a local notification is posted (see `CompletionNotifier`).
@MainActor
final class LongRunningTasks: ObservableObject {
    static let shared = LongRunningTasks()

    /// Active tasks by stable id -> menu-bar label.
    @Published private(set) var activeLabels: [String: String] = [:]

    /// Live menu-bar text while anything runs, empty otherwise.
    var menuBarTitle: String {
        guard let first = activeLabels.values.first else { return "" }
        return "⏳ \(first)"
    }

    func begin(id: String, label: String) {
        activeLabels[id] = label
        CompletionNotifier.ensureAuthorization()
        NotificationCenter.default.post(name: .longRunningTasksChanged, object: nil)
    }

    /// Ends a task. When `notifyTitle` is given, a completion notification
    /// is posted; pass nil for silent phases (e.g. a measurement pass).
    func end(id: String, notifyTitle: String? = nil, notifyBody: String = "") {
        activeLabels.removeValue(forKey: id)
        NotificationCenter.default.post(name: .longRunningTasksChanged, object: nil)
        if let notifyTitle {
            CompletionNotifier.notify(id: id, title: notifyTitle, body: notifyBody)
        }
    }
}

/// Immediate local notifications for finished long tasks. Authorization is
/// requested from the user-initiated action that starts the task, and all
/// calls are no-ops outside a real .app bundle (unit tests).
enum CompletionNotifier {
    private static var inAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func ensureAuthorization() {
        guard inAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    static func notify(id: String, title: String, body: String) {
        guard inAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "LONG_TASK_COMPLETE"
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
