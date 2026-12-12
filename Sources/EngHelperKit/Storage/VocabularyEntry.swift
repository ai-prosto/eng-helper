import Foundation

/// One saved word. The entry keeps every card field plus the date it
/// was first saved, so the full card rebuilds from disk alone (BEH-13),
/// and the review state the quiz advances: the current streak, the
/// date the word was mastered (nil while it is still being reviewed)
/// and the date of the last quiz answer.
///
/// Files written before the quiz existed carry none of the review
/// fields; they decode with streak 0 and no dates, so an old
/// vocabulary.json keeps working as-is.
public struct VocabularyEntry: Equatable, Codable, Sendable {
    /// Correct answers in a row that master a word (README rule).
    public static let masteryStreak = 5

    public let word: String
    public let ipa: String?
    public let gloss: String
    public let meanings: [Meaning]
    public let addedAt: Date
    public let streak: Int
    public let masteredAt: Date?
    public let lastReviewedAt: Date?
    /// Plausible-but-wrong glosses generated for this word, used as
    /// extra quiz distractors while the vocabulary is too small to
    /// supply enough real ones. Empty until (and unless) a generator
    /// has run for the word.
    public let llmDistractors: [String]

    public init(
        word: String,
        ipa: String?,
        gloss: String,
        meanings: [Meaning],
        addedAt: Date,
        streak: Int = 0,
        masteredAt: Date? = nil,
        lastReviewedAt: Date? = nil,
        llmDistractors: [String] = []
    ) {
        self.word = word
        self.ipa = ipa
        self.gloss = gloss
        self.meanings = meanings
        // The file stores whole-second ISO-8601 dates, so truncate up
        // front: the entry stays `==` to its reloaded copy.
        self.addedAt = Self.wholeSecond(addedAt)
        self.streak = streak
        self.masteredAt = masteredAt.map(Self.wholeSecond)
        self.lastReviewedAt = lastReviewedAt.map(Self.wholeSecond)
        self.llmDistractors = llmDistractors
    }

    public init(card: WordCard, addedAt: Date) {
        self.init(
            word: card.word,
            ipa: card.ipa,
            gloss: card.gloss,
            meanings: card.meanings,
            addedAt: addedAt
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            word: try container.decode(String.self, forKey: .word),
            ipa: try container.decodeIfPresent(String.self, forKey: .ipa),
            gloss: try container.decode(String.self, forKey: .gloss),
            meanings: try container.decode([Meaning].self, forKey: .meanings),
            addedAt: try container.decode(Date.self, forKey: .addedAt),
            streak: try container.decodeIfPresent(Int.self, forKey: .streak) ?? 0,
            masteredAt: try container.decodeIfPresent(Date.self, forKey: .masteredAt),
            lastReviewedAt: try container.decodeIfPresent(Date.self, forKey: .lastReviewedAt),
            llmDistractors: try container.decodeIfPresent(
                [String].self, forKey: .llmDistractors
            ) ?? []
        )
    }

    /// The stored card, reassembled without any lookup.
    public var card: WordCard {
        WordCard(word: word, ipa: ipa, gloss: gloss, meanings: meanings)
    }

    /// A mastered word is out of the review rotation but stays in the
    /// list and in exports.
    public var isMastered: Bool {
        masteredAt != nil
    }

    /// When this entry was last touched — used by the import merge to
    /// pick the fresher card of two.
    public var activityAt: Date {
        lastReviewedAt ?? addedAt
    }

    /// The entry after one quiz answer: a correct answer bumps the
    /// streak and masters the word when it reaches `masteryStreak`; a
    /// wrong answer resets the streak. Either way the answer date is
    /// recorded.
    public func answering(correct: Bool, at date: Date) -> VocabularyEntry {
        let newStreak = correct ? streak + 1 : 0
        let newMasteredAt = masteredAt
            ?? (newStreak >= Self.masteryStreak ? date : nil)
        return VocabularyEntry(
            word: word,
            ipa: ipa,
            gloss: gloss,
            meanings: meanings,
            addedAt: addedAt,
            streak: newStreak,
            masteredAt: newMasteredAt,
            lastReviewedAt: date,
            llmDistractors: llmDistractors
        )
    }

    /// The same entry with generated distractors attached.
    public func withLLMDistractors(_ distractors: [String]) -> VocabularyEntry {
        VocabularyEntry(
            word: word,
            ipa: ipa,
            gloss: gloss,
            meanings: meanings,
            addedAt: addedAt,
            streak: streak,
            masteredAt: masteredAt,
            lastReviewedAt: lastReviewedAt,
            llmDistractors: distractors
        )
    }

    private static func wholeSecond(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

extension String {
    /// The one case-insensitive key for matching words and deduping
    /// glosses. Every comparer (store duplicates and updates, import
    /// merge, quiz distractors) must use this same fold: mixing
    /// `lowercased()` with `caseInsensitiveCompare` disagrees on some
    /// Unicode pairs (Turkish İ) and could sneak a duplicate past the
    /// one-entry-per-word rule.
    var vocabularyKey: String {
        folding(options: .caseInsensitive, locale: nil)
    }
}
