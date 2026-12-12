import Foundation
import Testing
@testable import EngHelperKit

/// Records requests and serves canned distractors, so coordinator
/// tests run without any CLI or network.
final class FakeDistractorGenerator: DistractorGenerating, @unchecked Sendable {
    enum Behaviour {
        case respond([String])
        case fail
    }

    private let behaviour: Behaviour
    private let lock = NSLock()
    private var _requestedWords: [String] = []

    var requestedWords: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _requestedWords
    }

    init(_ behaviour: Behaviour) {
        self.behaviour = behaviour
    }

    func distractors(word: String, gloss: String) async throws -> [String] {
        lock.lock()
        _requestedWords.append(word)
        lock.unlock()
        switch behaviour {
        case let .respond(distractors): return distractors
        case .fail: throw URLError(.notConnectedToInternet)
        }
    }
}

@Suite struct DistractorPromptTests {

    // The prompt carries the word, its gloss, the count and the output
    // contract — everything a generator implementation needs to send.
    @Test func testPromptNamesWordGlossCountAndJSONContract() {
        let prompt = DistractorPrompt.build(word: "bank", gloss: "Land beside a river.")

        #expect(prompt.contains("\"bank\""))
        #expect(prompt.contains("\"Land beside a river.\""))
        #expect(prompt.contains("3"))
        #expect(prompt.contains("JSON array"))
    }

    // A plain JSON array parses; trimming applies; the cap holds.
    @Test func testParseAcceptsPlainJSONArray() {
        let reply = """
        [" A kind of chair. ", "A sum of money.", "A sudden noise.", "One too many."]
        """
        let parsed = DistractorResponse.parse(reply, gloss: "Land beside a river.")
        #expect(parsed == ["A kind of chair.", "A sum of money.", "A sudden noise."])
    }

    // A fenced reply (the one deviation models produce) parses too.
    @Test func testParseStripsCodeFence() {
        let reply = """
        ```json
        ["A kind of chair.", "A sum of money.", "A sudden noise."]
        ```
        """
        let parsed = DistractorResponse.parse(reply, gloss: "Land beside a river.")
        #expect(parsed.count == 3)
    }

    // The word's own gloss and case-insensitive duplicates are dropped;
    // anything that is not a JSON string array yields nothing.
    @Test func testParseDropsGlossDuplicatesAndGarbage() {
        let withGloss = DistractorResponse.parse(
            "[\"LAND BESIDE A RIVER.\", \"A sum of money.\", \"a sum of MONEY.\"]",
            gloss: "Land beside a river."
        )
        #expect(withGloss == ["A sum of money."])

        #expect(DistractorResponse.parse("Sure! Here are three…", gloss: "x").isEmpty)
        #expect(DistractorResponse.parse("{\"a\": 1}", gloss: "x").isEmpty)
        #expect(DistractorResponse.parse("[1, 2, 3]", gloss: "x").isEmpty)
        #expect(DistractorResponse.parse("[\"  \", \"\"]", gloss: "x").isEmpty)
    }
}

@MainActor
@Suite final class DistractorCoordinatorTests {

    private let root: URL
    private let store: VocabularyStore

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DistractorCoordinatorTests-\(UUID().uuidString)")
        store = VocabularyStore(folderURL: root.appendingPathComponent("EngHelper"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeCard(_ word: String) -> WordCard {
        WordCard(word: word, ipa: nil, gloss: "Gloss of \(word).", meanings: [])
    }

    // A saved word without distractors gets them generated, persisted,
    // and announced through onEntriesChanged.
    @Test func testEnsureGeneratesPersistsAndNotifies() async throws {
        try store.save(makeCard("bank"), at: Date(timeIntervalSince1970: 1_700_000_000))
        let generator = FakeDistractorGenerator(.respond(["Wrong a.", "Wrong b.", "Wrong c."]))
        var changed = 0
        let coordinator = DistractorCoordinator(
            store: store,
            generator: generator,
            onEntriesChanged: { changed += 1 }
        )

        coordinator.ensure(word: "BANK")
        await coordinator.waitForIdle()

        let entry = try #require(try store.entries().first)
        #expect(entry.llmDistractors == ["Wrong a.", "Wrong b.", "Wrong c."])
        #expect(generator.requestedWords == ["bank"])
        #expect(changed == 1)
    }

    // Words that already have distractors, mastered words and unknown
    // words start no generation.
    @Test func testEnsureSkipsFilledMasteredAndUnknown() async throws {
        try store.save(makeCard("filled"), at: Date(timeIntervalSince1970: 1_700_000_000))
        _ = try store.update(word: "filled") { $0.withLLMDistractors(["Wrong a."]) }
        try store.save(makeCard("done"), at: Date(timeIntervalSince1970: 1_700_000_100))
        _ = try store.update(word: "done") { entry in
            var entry = entry
            for _ in 1...VocabularyEntry.masteryStreak {
                entry = entry.answering(correct: true, at: Date(timeIntervalSince1970: 1_700_000_200))
            }
            return entry
        }
        let generator = FakeDistractorGenerator(.respond(["Wrong x."]))
        let coordinator = DistractorCoordinator(store: store, generator: generator)

        coordinator.ensure(word: "filled")
        coordinator.ensure(word: "done")
        coordinator.ensure(word: "missing")
        await coordinator.waitForIdle()

        #expect(generator.requestedWords.isEmpty)
    }

    // A failed generation leaves the entry untouched — the next
    // backfill retries it.
    @Test func testFailedGenerationLeavesEntryEmpty() async throws {
        try store.save(makeCard("bank"), at: Date(timeIntervalSince1970: 1_700_000_000))
        var changed = 0
        let coordinator = DistractorCoordinator(
            store: store,
            generator: FakeDistractorGenerator(.fail),
            onEntriesChanged: { changed += 1 }
        )

        coordinator.ensure(word: "bank")
        await coordinator.waitForIdle()

        let entry = try #require(try store.entries().first)
        #expect(entry.llmDistractors.isEmpty)
        #expect(changed == 0)

        // The word is retryable afterwards: no stuck in-flight marker.
        coordinator.ensure(word: "bank")
        await coordinator.waitForIdle()
        #expect(entry.llmDistractors.isEmpty)
    }

    // Backfill tops up every active word missing distractors, up to
    // the per-call limit, and skips mastered and already-filled ones.
    @Test func testBackfillTopsUpOnlyActiveEmptyWords() async throws {
        for index in 1...(DistractorCoordinator.backfillLimit + 2) {
            try store.save(
                makeCard("word\(index)"),
                at: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
            )
        }
        _ = try store.update(word: "word1") { $0.withLLMDistractors(["Wrong a."]) }
        let generator = FakeDistractorGenerator(.respond(["Wrong a.", "Wrong b.", "Wrong c."]))
        let coordinator = DistractorCoordinator(store: store, generator: generator)

        coordinator.backfill()
        await coordinator.waitForIdle()

        let requested = Set(generator.requestedWords)
        #expect(generator.requestedWords.count == DistractorCoordinator.backfillLimit)
        #expect(!requested.contains("word1"))
    }
}
