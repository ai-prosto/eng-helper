import Foundation
import Testing
@testable import EngHelperKit

/// Records schedule/cancel calls so coordinator tests can assert on
/// what the app would hand the notification center.
@MainActor
final class SpyReminder: ReviewReminding {
    enum Call: Equatable {
        case authorization
        case schedule(Date, dueCount: Int)
        case cancel
    }

    private(set) var calls: [Call] = []

    func requestAuthorization() {
        calls.append(.authorization)
    }

    func schedule(at date: Date, dueCount: Int) {
        calls.append(.schedule(date, dueCount: dueCount))
    }

    func cancel() {
        calls.append(.cancel)
    }
}

@Suite struct ReviewScheduleTests {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ hour: Int, _ minute: Int = 0, day: Int = 10) -> Date {
        calendar.date(from: DateComponents(
            year: 2026, month: 12, day: day, hour: hour, minute: minute
        ))!
    }

    // The next slot is today's first upcoming review time: before 09:00
    // it is 09:00, between slots it is the following one.
    @Test func testNextTimeIsTheUpcomingSlotToday() {
        let schedule = ReviewSchedule()

        #expect(schedule.nextTime(after: date(7, 30), calendar: calendar) == date(9))
        #expect(schedule.nextTime(after: date(9, 1), calendar: calendar) == date(14))
        #expect(schedule.nextTime(after: date(15, 59), calendar: calendar) == date(20))
    }

    // A slot never fires "now": exactly at 09:00 the next one is 14:00.
    @Test func testNextTimeIsStrictlyAfterTheGivenMoment() {
        let schedule = ReviewSchedule()

        #expect(schedule.nextTime(after: date(9), calendar: calendar) == date(14))
    }

    // Past the last slot the schedule rolls to tomorrow's first one.
    @Test func testNextTimeRollsToTomorrowAfterTheLastSlot() {
        let schedule = ReviewSchedule()

        #expect(schedule.nextTime(after: date(21, 15), calendar: calendar) == date(9, day: 11))
    }

    // Custom hours are honoured and sorted.
    @Test func testCustomHoursAreSorted() {
        let schedule = ReviewSchedule(hours: [22, 6])

        #expect(schedule.nextTime(after: date(7), calendar: calendar) == date(22))
        #expect(schedule.nextTime(after: date(23), calendar: calendar) == date(6, day: 11))
    }
}

@MainActor
@Suite final class ReviewReminderCoordinatorTests {

    private let root: URL
    private let store: VocabularyStore
    private let reminder = SpyReminder()
    private let now = Date(timeIntervalSince1970: 1_766_000_000)

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReviewReminderCoordinatorTests-\(UUID().uuidString)")
        store = VocabularyStore(folderURL: root.appendingPathComponent("EngHelper"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeCoordinator() -> ReviewReminderCoordinator {
        ReviewReminderCoordinator(
            store: store,
            reminder: reminder,
            now: { [now] in now }
        )
    }

    private func save(_ word: String, mastered: Bool = false) throws {
        try store.save(WordCard(word: word, ipa: nil, gloss: "Gloss of \(word).", meanings: []))
        if mastered {
            try store.update(word: word) {
                VocabularyEntry(
                    word: $0.word, ipa: $0.ipa, gloss: $0.gloss,
                    meanings: $0.meanings, addedAt: $0.addedAt,
                    streak: 5, masteredAt: Date(timeIntervalSince1970: 1_765_000_000)
                )
            }
        }
    }

    // With active words, refresh() aims one reminder at the schedule's
    // next slot and names how many words wait; mastered words don't
    // count.
    @Test func testRefreshSchedulesNextSlotWithActiveCount() throws {
        try save("bank")
        try save("river")
        try save("done", mastered: true)
        let coordinator = makeCoordinator()

        coordinator.refresh()

        let expected = ReviewSchedule().nextTime(after: now)
        #expect(reminder.calls == [.schedule(expected, dueCount: 2)])
        #expect(expected > now)
    }

    // Nothing to review — an empty store, or every word mastered —
    // cancels the pending reminder instead of nagging.
    @Test func testRefreshCancelsWhenNothingToReview() throws {
        let coordinator = makeCoordinator()
        coordinator.refresh()

        try save("done", mastered: true)
        coordinator.refresh()

        #expect(reminder.calls == [.cancel, .cancel])
    }

    // Each refresh replaces the aim — the coordinator always schedules
    // from the current store state.
    @Test func testRefreshRecomputesFromTheStoreEachTime() throws {
        try save("bank")
        let coordinator = makeCoordinator()

        coordinator.refresh()
        try save("river")
        coordinator.refresh()

        let expected = ReviewSchedule().nextTime(after: now)
        #expect(reminder.calls == [
            .schedule(expected, dueCount: 1),
            .schedule(expected, dueCount: 2),
        ])
    }
}
