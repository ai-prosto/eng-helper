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

    func requestAuthorization(completion: @escaping @MainActor () -> Void) {
        calls.append(.authorization)
        completion()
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

    // Hours outside a day are dropped; an all-invalid or empty list
    // falls back to the defaults instead of leaving no slot to aim at.
    @Test func testInvalidHoursFallBackToDefaults() {
        #expect(ReviewSchedule(hours: [25, -1, 10]).hours == [10])
        #expect(ReviewSchedule(hours: []).hours == ReviewSchedule.defaultHours)
        #expect(ReviewSchedule(hours: [24, -5]).hours == ReviewSchedule.defaultHours)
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

    // With a quizzable vocabulary, refresh() aims one reminder at the
    // schedule's next slot and names how many questions the session
    // will ask; mastered words are not questions.
    @Test func testRefreshSchedulesNextSlotWithActiveCount() throws {
        for word in ["bank", "river", "cloud", "candle"] {
            try save(word)
        }
        try save("done", mastered: true)
        let coordinator = makeCoordinator()

        coordinator.refresh()

        let expected = ReviewSchedule().nextTime(after: now)
        #expect(reminder.calls == [.schedule(expected, dueCount: 4)])
        #expect(expected > now)
    }

    // The count is the upcoming session, not the whole backlog: it
    // caps at the quiz's session size.
    @Test func testRefreshCountsTheUpcomingSession() throws {
        for index in 1...12 {
            try save("word\(index)")
        }
        let coordinator = makeCoordinator()

        coordinator.refresh()

        let expected = ReviewSchedule().nextTime(after: now)
        #expect(reminder.calls == [.schedule(expected, dueCount: QuizEngine.sessionSize)])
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

    // Too few distinct glosses for a question: a reminder would open a
    // dead-end "add more words" screen, so none is scheduled.
    @Test func testRefreshCancelsWhenQuizUnbuildable() throws {
        try save("bank")
        try save("river")
        try save("done", mastered: true)
        let coordinator = makeCoordinator()

        coordinator.refresh()

        #expect(reminder.calls == [.cancel])
    }

    // Each refresh replaces the aim — the coordinator always schedules
    // from the current store state.
    @Test func testRefreshRecomputesFromTheStoreEachTime() throws {
        for word in ["bank", "river", "cloud", "candle"] {
            try save(word)
        }
        let coordinator = makeCoordinator()

        coordinator.refresh()
        try save("anchor")
        coordinator.refresh()

        let expected = ReviewSchedule().nextTime(after: now)
        #expect(reminder.calls == [
            .schedule(expected, dueCount: 4),
            .schedule(expected, dueCount: 5),
        ])
    }

    // A store that fails to read keeps the pending reminder: a corrupt
    // file must not silently disable reminders.
    @Test func testRefreshKeepsPendingReminderWhenStoreUnreadable() throws {
        for word in ["bank", "river", "cloud", "candle"] {
            try save(word)
        }
        let coordinator = makeCoordinator()
        coordinator.refresh()

        try Data("not json".utf8).write(to: store.fileURL)
        coordinator.refresh()

        let expected = ReviewSchedule().nextTime(after: now)
        #expect(reminder.calls == [.schedule(expected, dueCount: 4)])
    }
}
