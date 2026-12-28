import Foundation
import FreefallCore
import UserNotifications

/// Sends a single native macOS notification when a Matry task finishes.
final class TaskNotifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = TaskNotifier()

    private var configured = false

    func configure() {
        guard !configured, Bundle.main.bundleURL.pathExtension == "app" else { return }
        configured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notifyDone(task: TaskUpdated, bodyOverride: String? = nil) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        configure()

        let content = UNMutableNotificationContent()
        content.title = "Matry — Task Done"
        if let override = bodyOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            content.body = override
        } else {
            content.body = Self.summaryBody(for: task)
        }
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "matry.task.done.\(task.task_id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    static func summaryBody(for task: TaskUpdated) -> String {
        let internalPrefixes = ["auto-open:", "auto-open skipped:", "retrying once", "instant:"]
        if let note = task.notes?.reversed().first(where: { n in
            let trimmed = n.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            let lower = trimmed.lowercased()
            return !internalPrefixes.contains(where: { lower.hasPrefix($0) })
        }) {
            return note.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Finished your request." : title
    }

    // Show the banner and play sound even when Matry's popover/settings window is active.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
