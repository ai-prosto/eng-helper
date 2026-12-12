import Foundation
import Testing
@testable import EngHelperKit

/// The review state on `VocabularyEntry` and the store's update path
/// the quiz writes through.
@Suite final class VocabularyReviewTests {

    private let root: URL
    private let folder: URL
    private let store: VocabularyStore

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VocabularyReviewTests-\(UUID().uuidString)")
        folder = root.appendingPathComponent("EngHelper")
        store = VocabularyStore(folderURL: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeCard(_ word: String, gloss: String = "A unit of language.") -> WordCard {
        WordCard(word: word, ipa: "/wɜːd/", gloss: gloss, meanings: [
            Meaning(partOfSpeech: "noun", definitions: [
                Definition(definition: gloss),
            ]),
        ])
    }

    // A vocabulary.json written before the quiz existed has no review
    // fields; it must decode as-is, with the defaults.
    @Test func testOldFormatEntriesDecodeWithDefaults() throws {
        let oldFormat = """
        [
          {
            "word" : "bank",
            "ipa" : "/bæŋk/",
            "gloss" : "Land beside a river.",
            "meanings" : [],
            "addedAt" : "2025-11-18T12:00:00Z"
          }
        ]
        """
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(oldFormat.utf8).write(to: store.fileURL)

        let entry = try #require(try store.entries().first)
        #expect(entry.word == "bank")
        #expect(entry.streak == 0)
        #expect(entry.masteredAt == nil)
        #expect(entry.lastReviewedAt == nil)
        #expect(!entry.isMastered)
        #expect(entry.llmDistractors.isEmpty)
    }

    // Generated distractors persist through disk and survive quiz
    // answers unchanged.
    @Test func testLLMDistractorsRoundTripAndSurviveAnswers() throws {
        try store.save(makeCard("bank"), at: Date(timeIntervalSince1970: 1_700_000_000))
        let distractors = ["Wrong a.", "Wrong b.", "Wrong c."]
        let updated = try #require(
            try store.update(word: "bank") { $0.withLLMDistractors(distractors) }
        )
        #expect(updated.llmDistractors == distractors)

        let reloaded = try #require(try VocabularyStore(folderURL: folder).entries().first)
        #expect(reloaded.llmDistractors == distractors)

        let answered = reloaded.answering(
            correct: true, at: Date(timeIntervalSince1970: 1_700_100_000)
        )
        #expect(answered.llmDistractors == distractors)
    }

    // The review fields survive the disk round trip unchanged.
    @Test func testReviewFieldsRoundTripThroughDisk() throws {
        try store.save(makeCard("bank"), at: Date(timeIntervalSince1970: 1_700_000_000))
        let reviewed = Date(timeIntervalSince1970: 1_700_100_000.6)
        let updated = try #require(
            try store.update(word: "bank") { $0.answering(correct: true, at: reviewed) }
        )

        let reloaded = try #require(try VocabularyStore(folderURL: folder).entries().first)
        #expect(reloaded == updated)
        #expect(reloaded.streak == 1)
        #expect(reloaded.lastReviewedAt == Date(timeIntervalSince1970: 1_700_100_000))
    }

    // Review rules: a correct answer bumps the streak, the fifth one
    // masters the word, a wrong answer resets the streak to zero.
    @Test func testAnsweringBumpsResetsAndMastersAtFive() {
        var entry = VocabularyEntry(
            card: makeCard("bank"),
            addedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let date = Date(timeIntervalSince1970: 1_700_100_000)

        for turn in 1...4 {
            entry = entry.answering(correct: true, at: date)
            #expect(entry.streak == turn)
            #expect(!entry.isMastered)
        }

        let reset = entry.answering(correct: false, at: date)
        #expect(reset.streak == 0)
        #expect(!reset.isMastered)
        #expect(reset.lastReviewedAt == date)

        let mastered = entry.answering(correct: true, at: date)
        #expect(mastered.streak == 5)
        #expect(mastered.masteredAt == date)
    }

    // update() rewrites just the matched word — matched ignoring case —
    // keeping its added date and the list order.
    @Test func testUpdateRewritesMatchedWordKeepingDateAndOrder() throws {
        try store.save(makeCard("first"), at: Date(timeIntervalSince1970: 1_700_000_000))
        try store.save(makeCard("second"), at: Date(timeIntervalSince1970: 1_700_100_000))
        try store.save(makeCard("third"), at: Date(timeIntervalSince1970: 1_700_200_000))

        let updated = try #require(try store.update(word: "SECOND") {
            $0.answering(correct: true, at: Date(timeIntervalSince1970: 1_700_300_000))
        })

        #expect(updated.word == "second")
        #expect(updated.addedAt == Date(timeIntervalSince1970: 1_700_100_000))

        let entries = try store.entries()
        #expect(entries.map(\.word) == ["third", "second", "first"])
        #expect(entries.map(\.streak) == [0, 1, 0])
    }

    // An unknown word updates nothing: nil back, bytes untouched.
    @Test func testUpdateUnknownWordReturnsNilAndWritesNothing() throws {
        try store.save(makeCard("bank"))
        let before = try Data(contentsOf: store.fileURL)

        let result = try store.update(word: "river") {
            $0.answering(correct: true, at: Date())
        }

        #expect(result == nil)
        #expect(try Data(contentsOf: store.fileURL) == before)
    }
}
