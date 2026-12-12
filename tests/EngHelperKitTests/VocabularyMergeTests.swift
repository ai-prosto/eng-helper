import Foundation
import Testing
@testable import EngHelperKit

/// Shared builder for merge and quiz tests: a full entry with explicit
/// dates and review state.
func makeEntry(
    _ word: String,
    gloss: String? = nil,
    addedAt: TimeInterval,
    streak: Int = 0,
    masteredAt: TimeInterval? = nil,
    lastReviewedAt: TimeInterval? = nil,
    llmDistractors: [String] = []
) -> VocabularyEntry {
    VocabularyEntry(
        word: word,
        ipa: "/\(word)/",
        gloss: gloss ?? "Gloss of \(word).",
        meanings: [
            Meaning(partOfSpeech: "noun", definitions: [
                Definition(definition: gloss ?? "Gloss of \(word)."),
            ]),
        ],
        addedAt: Date(timeIntervalSince1970: addedAt),
        streak: streak,
        masteredAt: masteredAt.map(Date.init(timeIntervalSince1970:)),
        lastReviewedAt: lastReviewedAt.map(Date.init(timeIntervalSince1970:)),
        llmDistractors: llmDistractors
    )
}

@Suite struct VocabularyMergeTests {

    // Words absent locally come in as new entries and are counted;
    // the result stays newest-first by added date.
    @Test func testMergeAddsNewWordsAndCountsThem() {
        let local = [makeEntry("bank", addedAt: 1_700_200_000)]
        let imported = [
            makeEntry("river", addedAt: 1_700_300_000),
            makeEntry("shore", addedAt: 1_700_100_000),
        ]

        let (entries, summary) = VocabularyMerge.merge(local: local, imported: imported)

        #expect(entries.map(\.word) == ["river", "bank", "shore"])
        #expect(summary == MergeSummary(added: 2, merged: 0))
    }

    // A matched word keeps the earliest added date.
    @Test func testMergeKeepsEarliestAddedDate() {
        let (entries, summary) = VocabularyMerge.merge(
            local: [makeEntry("bank", addedAt: 1_700_200_000)],
            imported: [makeEntry("bank", addedAt: 1_700_000_000)]
        )

        #expect(entries.count == 1)
        #expect(entries.first?.addedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(summary == MergeSummary(added: 0, merged: 1))
    }

    // Progress merges to the best of both sides: a mastered copy beats
    // any streak.
    @Test func testMergeMasteredBeatsStreak() {
        let (entries, _) = VocabularyMerge.merge(
            local: [makeEntry("bank", addedAt: 1_700_000_000, streak: 4)],
            imported: [makeEntry(
                "bank",
                addedAt: 1_700_000_000,
                streak: 5,
                masteredAt: 1_700_100_000
            )]
        )

        let merged = entries[0]
        #expect(merged.isMastered)
        #expect(merged.masteredAt == Date(timeIntervalSince1970: 1_700_100_000))
        #expect(merged.streak == 5)
    }

    // Neither side mastered: the larger streak and the latest review
    // date win.
    @Test func testMergeTakesMaxStreakAndLatestReview() {
        let (entries, _) = VocabularyMerge.merge(
            local: [makeEntry(
                "bank",
                addedAt: 1_700_000_000,
                streak: 2,
                lastReviewedAt: 1_700_300_000
            )],
            imported: [makeEntry(
                "bank",
                addedAt: 1_700_000_000,
                streak: 3,
                lastReviewedAt: 1_700_200_000
            )]
        )

        let merged = entries[0]
        #expect(merged.streak == 3)
        #expect(merged.lastReviewedAt == Date(timeIntervalSince1970: 1_700_300_000))
        #expect(!merged.isMastered)
    }

    // The card fields come from the side that was active more recently.
    @Test func testMergeCardComesFromLaterActivity() {
        let local = makeEntry(
            "bank",
            gloss: "Old local gloss.",
            addedAt: 1_700_000_000,
            lastReviewedAt: 1_700_100_000
        )
        let imported = makeEntry(
            "Bank",
            gloss: "Fresh imported gloss.",
            addedAt: 1_700_050_000,
            lastReviewedAt: 1_700_200_000
        )

        let (entries, _) = VocabularyMerge.merge(local: [local], imported: [imported])

        let merged = entries[0]
        #expect(merged.word == "Bank")
        #expect(merged.gloss == "Fresh imported gloss.")
        #expect(merged.addedAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    // Generated distractors travel with the card side; the other
    // side's set fills in only when the card side has none and both
    // sides agree on the gloss.
    @Test func testMergeDistractorsFollowCardOrFillIn() {
        // Card side (imported, fresher) has its own distractors: kept.
        let localWithOld = makeEntry(
            "bank", gloss: "Money house.", addedAt: 1_700_000_000,
            lastReviewedAt: 1_700_100_000, llmDistractors: ["Old a.", "Old b.", "Old c."]
        )
        let importedFresh = makeEntry(
            "bank", gloss: "River edge.", addedAt: 1_700_000_000,
            lastReviewedAt: 1_700_200_000, llmDistractors: ["New a.", "New b.", "New c."]
        )
        let (kept, _) = VocabularyMerge.merge(local: [localWithOld], imported: [importedFresh])
        #expect(kept[0].llmDistractors == ["New a.", "New b.", "New c."])

        // Card side empty, same gloss on both sides: the other side's
        // distractors fill in.
        let localFilled = makeEntry(
            "shore", gloss: "Land by water.", addedAt: 1_700_000_000,
            llmDistractors: ["Wrong a.", "Wrong b.", "Wrong c."]
        )
        let importedEmpty = makeEntry(
            "shore", gloss: "Land by water.", addedAt: 1_700_000_000,
            lastReviewedAt: 1_700_200_000
        )
        let (filled, _) = VocabularyMerge.merge(local: [localFilled], imported: [importedEmpty])
        #expect(filled[0].llmDistractors == ["Wrong a.", "Wrong b.", "Wrong c."])

        // Card side empty and the glosses differ: foreign distractors
        // could contradict the kept gloss, so none carry over.
        let localOtherGloss = makeEntry(
            "pitch", gloss: "A throw.", addedAt: 1_700_000_000,
            llmDistractors: ["Wrong a.", "Wrong b.", "Wrong c."]
        )
        let importedOtherGloss = makeEntry(
            "pitch", gloss: "Black tar.", addedAt: 1_700_000_000,
            lastReviewedAt: 1_700_200_000
        )
        let (dropped, _) = VocabularyMerge.merge(
            local: [localOtherGloss], imported: [importedOtherGloss]
        )
        #expect(dropped[0].llmDistractors.isEmpty)
    }

    // Matching ignores case, and an import identical to the local
    // entry counts as neither added nor merged.
    @Test func testMergeMatchesIgnoringCaseAndSkipsIdentical() {
        let bank = makeEntry("bank", addedAt: 1_700_000_000)
        var imported = makeEntry("BANK", addedAt: 1_700_000_000)
        imported = VocabularyEntry(
            word: imported.word,
            ipa: bank.ipa,
            gloss: bank.gloss,
            meanings: bank.meanings,
            addedAt: bank.addedAt
        )

        let (entries, summary) = VocabularyMerge.merge(local: [bank], imported: [imported])
        #expect(entries == [bank], "ties keep the local side, its casing included")
        #expect(summary == MergeSummary(added: 0, merged: 0))

        let (caseEntries, caseSummary) = VocabularyMerge.merge(
            local: [bank],
            imported: [makeEntry("BANK", addedAt: 1_699_000_000)]
        )
        #expect(caseEntries.count == 1)
        #expect(caseSummary == MergeSummary(added: 0, merged: 1))
    }
}

/// Export and import-merge through the store: the exported file is a
/// valid import on another machine.
@Suite final class VocabularyTransferTests {

    private let root: URL
    private let store: VocabularyStore
    private let other: VocabularyStore

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VocabularyTransferTests-\(UUID().uuidString)")
        store = VocabularyStore(folderURL: root.appendingPathComponent("EngHelper"))
        other = VocabularyStore(folderURL: root.appendingPathComponent("OtherMac"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeCard(_ word: String) -> WordCard {
        WordCard(word: word, ipa: nil, gloss: "Gloss of \(word).", meanings: [])
    }

    // Export writes a file that another store imports wholesale; the
    // progress travels with it.
    @Test func testExportedFileImportsIntoAnotherStore() throws {
        try store.save(makeCard("bank"), at: Date(timeIntervalSince1970: 1_700_000_000))
        try store.save(makeCard("river"), at: Date(timeIntervalSince1970: 1_700_100_000))
        try store.update(word: "bank") {
            $0.answering(correct: true, at: Date(timeIntervalSince1970: 1_700_200_000))
        }
        let exportURL = root.appendingPathComponent("export.json")
        try store.exportCopy(to: exportURL)

        try other.save(makeCard("shore"), at: Date(timeIntervalSince1970: 1_700_050_000))
        let summary = try other.importMerge(from: exportURL)

        #expect(summary == MergeSummary(added: 2, merged: 0))
        let entries = try other.entries()
        #expect(entries.map(\.word) == ["river", "shore", "bank"])
        let bank = try #require(entries.first { $0.word == "bank" })
        #expect(bank.streak == 1)
    }

    // A file that is not a vocabulary throws and leaves the store
    // untouched.
    @Test func testImportOfGarbageThrowsAndWritesNothing() throws {
        try store.save(makeCard("bank"))
        let before = try Data(contentsOf: store.fileURL)
        let garbageURL = root.appendingPathComponent("garbage.json")
        try Data("not a vocabulary".utf8).write(to: garbageURL)

        #expect(throws: (any Error).self) {
            try self.store.importMerge(from: garbageURL)
        }
        #expect(try Data(contentsOf: store.fileURL) == before)
    }
}
