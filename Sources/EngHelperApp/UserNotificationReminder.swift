import EngHelperKit
import UserNotifications
import os

/// `ReviewReminding` on top of `UNUserNotificationCenter`. Lives in the
/// app target because the notification center requires a real bundle:
/// under a bare `swift run` (no Info.plist) `current()` traps, so
/// `AppDelegate` only creates this when a bundle identifier exists.
///
/// One fixed request identifier means a new schedule replaces the
/// pending one — that is what collapses missed sessions into a single
/// notification.
@MainActor
final class UserNotificationReminder: ReviewReminding {
    static let requestIdentifier = "review-reminder"

    private let center = UNUserNotificationCenter.current()
    private let logger = Logger(subsystem: "EngHelper", category: "reminder")

    func requestAuthorization(completion: @escaping @MainActor () -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                self.logger.error("authorization failed: \(error.localizedDescription)")
            }
            Task { @MainActor in completion() }
        }
    }

    func schedule(at date: Date, dueCount: Int) {
        let content = UNMutableNotificationContent()
        content.title = "Time to review"
        content.body = "\(dueCount) word\(dueCount == 1 ? "" : "s") waiting in EngHelper"
        content.sound = .default

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(
            identifier: Self.requestIdentifier,
            content: content,
            trigger: trigger
        )
        center.add(request) { error in
            if let error {
                self.logger.error("scheduling failed: \(error.localizedDescription)")
            }
        }
    }

    func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestIdentifier])
    }
}
