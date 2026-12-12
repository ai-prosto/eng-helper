import Foundation

/// Notification abstraction, `Speaking`-style: the app provides the
/// `UNUserNotificationCenter`-backed implementation (which needs a real
/// bundle), the kit and its tests only know this protocol.
@MainActor
public protocol ReviewReminding: AnyObject {
    /// Asks the system once for permission to notify, and calls back
    /// when a decision exists — scheduling before the grant fails
    /// silently, so the first schedule belongs in the completion.
    func requestAuthorization(completion: @escaping @MainActor () -> Void)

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
        let entries: [VocabularyEntry]
        do {
            entries = try store.entries()
        } catch {
            // An unreadable store is not "nothing to review": keep
            // whatever reminder is already pending rather than
            // silently disabling reminders over a corrupt file.
            return
        }

        // Remind only when tapping the notification actually yields a
        // session: with too few distinct glosses the quiz is
        // unbuildable, and a reminder would be a dead end. The count
        // names the questions the session will ask, not the whole
        // backlog.
        var rng = SystemRandomNumberGenerator()
        let questions = QuizEngine.build(from: entries, using: &rng)
        guard !questions.isEmpty else {
            reminder.cancel()
            return
        }
        reminder.schedule(at: schedule.nextTime(after: now()), dueCount: questions.count)
    }
}
