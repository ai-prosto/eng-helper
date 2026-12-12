import Foundation

/// One quiz question: a word and four glosses, exactly one of which is
/// the word's own.
public struct QuizQuestion: Equatable, Sendable {
    public let word: String
    public let options: [String]
    public let correctIndex: Int

    public init(word: String, options: [String], correctIndex: Int) {
        self.word = word
        self.options = options
        self.correctIndex = correctIndex
    }
}

/// Builds a quiz session from the vocabulary. Pure and seedable: all
/// randomness comes through the injected generator.
public enum QuizEngine {
    /// Words per session (README default).
    public static let sessionSize = 10
    /// Glosses per question: the right one plus three distractors.
    public static let optionCount = 4

    /// Questions for the most recently added active (not mastered)
    /// words, up to `size`. `entries` is expected newest-first, as
    /// `VocabularyStore.entries()` returns it.
    ///
    /// Distractors are glosses of other saved words — mastered ones
    /// included — plus the word's own generated `llmDistractors`, all
    /// deduplicated ignoring case and never equal to the right answer.
    /// A word whose combined pool is still smaller than three gets no
    /// question, so a tiny vocabulary with no generated distractors
    /// yields an empty session.
    public static func build(
        from entries: [VocabularyEntry],
        size: Int = sessionSize,
        using rng: inout some RandomNumberGenerator
    ) -> [QuizQuestion] {
        let quizzed = entries.filter { !$0.isMastered }.prefix(size)
        return quizzed.compactMap { entry in
            question(for: entry, among: entries, using: &rng)
        }
    }

    private static func question(
        for entry: VocabularyEntry,
        among entries: [VocabularyEntry],
        using rng: inout some RandomNumberGenerator
    ) -> QuizQuestion? {
        var seen: Set<String> = [entry.gloss.vocabularyKey]
        var pool: [String] = []
        for other in entries
        where other.word.vocabularyKey != entry.word.vocabularyKey {
            guard seen.insert(other.gloss.vocabularyKey).inserted else { continue }
            pool.append(other.gloss)
        }
        for distractor in entry.llmDistractors {
            guard seen.insert(distractor.vocabularyKey).inserted else { continue }
            pool.append(distractor)
        }
        guard pool.count >= optionCount - 1 else { return nil }

        var options = Array(pool.shuffled(using: &rng).prefix(optionCount - 1))
        options.append(entry.gloss)
        options.shuffle(using: &rng)
        guard let correctIndex = options.firstIndex(of: entry.gloss) else { return nil }
        return QuizQuestion(word: entry.word, options: options, correctIndex: correctIndex)
    }
}
