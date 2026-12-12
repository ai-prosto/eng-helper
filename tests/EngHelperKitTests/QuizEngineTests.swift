import Foundation
import Testing
@testable import EngHelperKit

/// SplitMix64: a tiny deterministic generator so quiz tests can pin
/// their shuffles to a seed.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@Suite struct QuizEngineTests {

    /// Twelve active words plus two mastered ones, newest first, with
    /// distinct glosses — like `VocabularyStore.entries()` returns.
    private func makeLibrary() -> [VocabularyEntry] {
        let active = (1...12).map { index in
            makeEntry(
                "word\(index)",
                addedAt: 1_700_000_000 - TimeInterval(index) * 100
            )
        }
        let mastered = (1...2).map { index in
            makeEntry(
                "done\(index)",
                addedAt: 1_690_000_000 - TimeInterval(index) * 100,
                streak: 5,
                masteredAt: 1_699_000_000
            )
        }
        return active + mastered
    }

    // A session quizzes the ten most recently added active words;
    // mastered ones are skipped as questions.
    @Test func testQuizTakesNewestActiveWordsUpToTen() {
        var rng = SeededGenerator(seed: 1)

        let questions = QuizEngine.build(from: makeLibrary(), using: &rng)

        #expect(questions.count == 10)
        #expect(questions.map(\.word) == (1...10).map { "word\($0)" })
    }

    // Each question offers four distinct glosses; the correct index
    // points at the quizzed word's own gloss and the rest belong to
    // other saved words.
    @Test func testQuestionHasFourOptionsWithCorrectGloss() {
        let library = makeLibrary()
        let glosses = Set(library.map(\.gloss))
        var rng = SeededGenerator(seed: 2)

        let questions = QuizEngine.build(from: library, using: &rng)

        for question in questions {
            #expect(question.options.count == 4)
            #expect(Set(question.options).count == 4, "options are distinct")
            #expect(question.options[question.correctIndex] == "Gloss of \(question.word).")
            #expect(question.options.allSatisfy { glosses.contains($0) },
                    "distractors come from the vocabulary itself")
        }
    }

    // Repeated glosses collapse: a word whose pool of distinct other
    // glosses is below three gets no question.
    @Test func testTooFewDistinctGlossesMakesNoQuiz() {
        let sameGloss = (1...6).map { index in
            makeEntry("word\(index)", gloss: "The same gloss.", addedAt: 1_700_000_000)
        }
        var rng = SeededGenerator(seed: 3)
        #expect(QuizEngine.build(from: sameGloss, using: &rng).isEmpty)

        let three = (1...3).map { index in
            makeEntry("word\(index)", addedAt: 1_700_000_000)
        }
        var rng2 = SeededGenerator(seed: 3)
        #expect(QuizEngine.build(from: three, using: &rng2).isEmpty)

        let four = (1...4).map { index in
            makeEntry("word\(index)", addedAt: 1_700_000_000)
        }
        var rng3 = SeededGenerator(seed: 3)
        #expect(QuizEngine.build(from: four, using: &rng3).count == 4)
    }

    // Mastered words still lend their glosses as distractors, so one
    // active word with three mastered ones is quizzable.
    @Test func testMasteredGlossesServeAsDistractors() {
        let library = [makeEntry("fresh", addedAt: 1_700_000_000)]
            + (1...3).map { index in
                makeEntry(
                    "done\(index)",
                    addedAt: 1_690_000_000,
                    streak: 5,
                    masteredAt: 1_699_000_000
                )
            }
        var rng = SeededGenerator(seed: 4)

        let questions = QuizEngine.build(from: library, using: &rng)

        #expect(questions.map(\.word) == ["fresh"])
        #expect(questions.first?.options.count == 4)
    }

    // Generated distractors make a tiny vocabulary quizzable: a single
    // saved word with three llmDistractors gets a full question.
    @Test func testLLMDistractorsFillSmallVocabulary() {
        let lone = [makeEntry(
            "fresh",
            addedAt: 1_700_000_000,
            llmDistractors: ["Wrong a.", "Wrong b.", "Wrong c."]
        )]
        var rng = SeededGenerator(seed: 5)

        let questions = QuizEngine.build(from: lone, using: &rng)

        #expect(questions.map(\.word) == ["fresh"])
        let question = questions[0]
        #expect(Set(question.options) == Set([
            "Gloss of fresh.", "Wrong a.", "Wrong b.", "Wrong c.",
        ]))
        #expect(question.options[question.correctIndex] == "Gloss of fresh.")
    }

    // A generated distractor that collides with the right answer or a
    // vocabulary gloss is dropped, never duplicated into the options.
    @Test func testLLMDistractorsNeverDuplicateGlosses() throws {
        let entries = [
            makeEntry(
                "fresh",
                gloss: "Newly made.",
                addedAt: 1_700_000_000,
                llmDistractors: ["NEWLY MADE.", "Gloss of other.", "Wrong a.", "Wrong b."]
            ),
            makeEntry("other", addedAt: 1_690_000_000),
        ]
        var rng = SeededGenerator(seed: 6)

        let questions = QuizEngine.build(from: entries, using: &rng)

        let fresh = questions.first { $0.word == "fresh" }
        let options = try #require(fresh).options
        #expect(Set(options) == Set([
            "Newly made.", "Gloss of other.", "Wrong a.", "Wrong b.",
        ]))
    }

    // The same seed builds the same session: all randomness flows
    // through the injected generator.
    @Test func testSeededGeneratorGivesDeterministicQuiz() {
        let library = makeLibrary()
        var first = SeededGenerator(seed: 42)
        var second = SeededGenerator(seed: 42)

        #expect(
            QuizEngine.build(from: library, using: &first)
                == QuizEngine.build(from: library, using: &second)
        )
    }
}
