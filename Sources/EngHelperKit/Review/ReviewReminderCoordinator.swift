import Foundation

/// Notification abstraction, `Speaking`-style: the app provides the
/// `UNUserNotificationCenter`-backed implementation (which needs a real
/// bundle), the kit and its tests only know this protocol.
@MainActor
public protocol ReviewReminding: AnyObject {
    /// Asks the system once for permission to notify.
    func requestAuthorization()

    /// Replaces the pending review reminder with one at `date` whose
    /// text names `dueCount` words. One reminder is pending at a time,
    /// so sessions missed while the Mac slept collapse into a single
    /// notification instead of piling up.
    func schedule(at date: Date, dueCount: Int)

    /// Removes the pending reminder.
    func cancel()
}

/// Keeps exactly one review reminder pending, aimed at the next slot
/// of the schedule — or none while there is nothing to review. Call
/// `refresh()` at launch and whenever the vocabulary or review state
/// may have changed; it recomputes from the store every time.
@MainActor
public final class ReviewReminderCoordinator {
    private let store: VocabularyStore
    private let reminder: ReviewReminding
    private let schedule: ReviewSchedule
    private let now: () -> Date

    public init(
        store: VocabularyStore,
        reminder: ReviewReminding,
        schedule: ReviewSchedule = ReviewSchedule(),
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.reminder = reminder
        self.schedule = schedule
        self.now = now
    }

    public func refresh() {
        let entries = (try? store.entries()) ?? []
        let dueCount = entries.filter { !$0.isMastered }.count
        guard dueCount > 0 else {
            reminder.cancel()
            return
        }
        reminder.schedule(at: schedule.nextTime(after: now()), dueCount: dueCount)
    }
}
