import Foundation
import Testing
@testable import EngHelperKit

@MainActor
@Suite final class QuizModelTests {

    private let root: URL
    private let store: VocabularyStore
    private let speaker = SpySpeaker()
    private let now = Date(timeIntervalSince1970: 1_700_500_000)
    private var entriesChanged = 0

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuizModelTests-\(UUID().uuidString)")
        store = VocabularyStore(folderURL: root.appendingPathComponent("EngHelper"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel() -> QuizModel {
        QuizModel(
            store: store,
            speaker: speaker,
            onEntriesChanged: { [weak self] in self?.entriesChanged += 1 },
            now: { [now] in now },
            rng: SeededGenerator(seed: 7)
        )
    }

    /// Saves `count` words with distinct glosses, newest last.
    private func saveWords(_ count: Int) throws {
        for index in 1...count {
            try store.save(
                WordCard(
                    word: "word\(index)",
                    ipa: nil,
                    gloss: "Gloss of word\(index).",
                    meanings: []
                ),
                at: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(index) * 100)
            )
        }
    }

    private func currentQuestion(_ model: QuizModel) throws -> QuizQuestion {
        switch model.phase {
        case let .question(question, _, _):
            return question
        default:
            throw TestAbort.wrongPhase
        }
    }

    private enum TestAbort: Error {
        case wrongPhase
    }

    // Starting builds a session and, like a card presentation, speaks
    // the quizzed word exactly once per question (design D-12).
    @Test func testStartPresentsQuestionAndSpeaksWordOnce() throws {
        try saveWords(5)
        let model = makeModel()

        model.start()

        let question = try currentQuestion(model)
        #expect(speaker.calls == [.speak(question.word)])

        model.replay()
        #expect(speaker.calls == [.speak(question.word), .speak(question.word)])
    }

    // Too few distinct glosses: the session never starts, and an
    // unreadable store says so instead of posing as a small one.
    @Test func testStartWithTooFewWordsIsUnavailable() throws {
        try saveWords(3)
        let model = makeModel()

        model.start()

        #expect(model.phase == .unavailable("Add a few more words to build a quiz"))
        #expect(speaker.calls.isEmpty)

        try Data("not json".utf8).write(to: store.fileURL)
        model.start()
        #expect(model.phase == .unavailable("The vocabulary file can't be read"))
    }

    // A correct answer bumps the streak, stamps the review date and is
    // on disk before any further taps; the entries callback fires so
    // the saved list repaints.
    @Test func testCorrectAnswerBumpsStreakAndPersists() throws {
        try saveWords(5)
        let model = makeModel()
        model.start()
        let question = try currentQuestion(model)

        model.answer(question.correctIndex)

        guard case let .answered(_, _, _, picked) = model.phase else {
            Issue.record("expected .answered, got \(model.phase)")
            return
        }
        #expect(picked == question.correctIndex)

        let entry = try #require(
            try store.entries().first { $0.word == question.word }
        )
        #expect(entry.streak == 1)
        #expect(entry.lastReviewedAt == now)
        #expect(!entry.isMastered)
        #expect(entriesChanged == 1)
    }

    // A wrong answer resets the streak to zero and persists that too.
    @Test func testWrongAnswerResetsStreakAndPersists() throws {
        try saveWords(5)
        let model = makeModel()
        model.start()
        let question = try currentQuestion(model)
        try store.update(word: question.word) {
            VocabularyEntry(
                word: $0.word, ipa: $0.ipa, gloss: $0.gloss,
                meanings: $0.meanings, addedAt: $0.addedAt,
                streak: 3
            )
        }
        let wrong = try #require(
            question.options.indices.first { $0 != question.correctIndex }
        )

        model.answer(wrong)

        let entry = try #require(
            try store.entries().first { $0.word == question.word }
        )
        #expect(entry.streak == 0)
        #expect(entry.lastReviewedAt == now)
    }

    // The fifth correct answer in a row masters the word; the session
    // summary names it.
    @Test func testFifthCorrectAnswerMastersWord() throws {
        try saveWords(5)
        let model = makeModel()
        model.start()
        var mastered: [String] = []

        // Answer every question correctly; each word needs one answer,
        // so pre-set the streaks to four.
        while case let .question(question, _, _) = model.phase {
            try store.update(word: question.word) {
                VocabularyEntry(
                    word: $0.word, ipa: $0.ipa, gloss: $0.gloss,
                    meanings: $0.meanings, addedAt: $0.addedAt,
                    streak: 4
                )
            }
            mastered.append(question.word)
            model.answer(question.correctIndex)
            model.next()
        }

        guard case let .summary(correct, wrong, newlyMastered) = model.phase else {
            Issue.record("expected .summary, got \(model.phase)")
            return
        }
        #expect(correct == 5)
        #expect(wrong == 0)
        #expect(newlyMastered == mastered)

        for word in mastered {
            let entry = try #require(try store.entries().first { $0.word == word })
            #expect(entry.isMastered)
            #expect(entry.masteredAt == now)
            #expect(entry.streak == 5)
        }
    }

    // A persistence failure mid-session must not be swallowed: the
    // session keeps going, but saveFailed tells the UI the answer's
    // review state never reached the disk.
    @Test func testFailedSaveIsSurfacedNotSwallowed() throws {
        try saveWords(5)
        let model = makeModel()
        model.start()
        let question = try currentQuestion(model)
        try Data("not json".utf8).write(to: store.fileURL)

        model.answer(question.correctIndex)

        #expect(model.saveFailed)
        guard case .answered = model.phase else {
            Issue.record("expected .answered, got \(model.phase)")
            return
        }
        #expect(entriesChanged == 1, "the list still gets to repaint")
    }

    // update() returning nil — the quizzed word left the store behind
    // the session's back — is a lost answer too, not a success.
    @Test func testMissingWordMarksSaveFailed() throws {
        try saveWords(5)
        let model = makeModel()
        model.start()
        let question = try currentQuestion(model)
        try FileManager.default.removeItem(at: store.fileURL)

        model.answer(question.correctIndex)

        #expect(model.saveFailed)

        // And a later successful write does not un-lose it: the flag
        // stays up for the rest of the session.
        try saveWords(5)
        model.next()
        if case let .question(next, _, _) = model.phase {
            model.answer(next.correctIndex)
            #expect(model.saveFailed)
        }
    }

    // One right, the rest wrong: the summary counts both, and finish()
    // returns to idle for the next session.
    @Test func testSessionEndsWithSummaryCounts() throws {
        try saveWords(5)
        let model = makeModel()
        model.start()
        var answered = 0

        while case let .question(question, _, _) = model.phase {
            if answered == 0 {
                model.answer(question.correctIndex)
            } else {
                let wrong = try #require(
                    question.options.indices.first { $0 != question.correctIndex }
                )
                model.answer(wrong)
            }
            answered += 1
            model.next()
        }

        #expect(model.phase == .summary(correct: 1, wrong: 4, newlyMastered: []))

        model.finish()
        #expect(model.phase == .idle)
    }
}
