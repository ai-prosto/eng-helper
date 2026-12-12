import Foundation

/// What an import did: how many incoming words were new and how many
/// combined with an entry already present.
public struct MergeSummary: Equatable, Sendable {
    public let added: Int
    public let merged: Int

    public init(added: Int, merged: Int) {
        self.added = added
        self.merged = merged
    }
}

/// Pure merge of two vocabularies, used by the import. Words match
/// ignoring case (the store's duplicate rule). For a matched word the
/// result keeps the best of both sides: the earliest added date, the
/// strongest review progress — mastered beats any streak, otherwise
/// the larger streak — the latest review date, and the card fields of
/// whichever side was active more recently (ties keep the local side).
public enum VocabularyMerge {
    public static func merge(
        local: [VocabularyEntry],
        imported: [VocabularyEntry]
    ) -> (entries: [VocabularyEntry], summary: MergeSummary) {
        var entries = local
        var indexByWord = Dictionary(
            local.enumerated().map { ($0.element.word.vocabularyKey, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )

        var added = 0
        var merged = 0
        for incoming in imported {
            if let index = indexByWord[incoming.word.vocabularyKey] {
                let combined = combine(local: entries[index], imported: incoming)
                if combined != entries[index] {
                    entries[index] = combined
                    merged += 1
                }
            } else {
                indexByWord[incoming.word.vocabularyKey] = entries.count
                entries.append(incoming)
                added += 1
            }
        }

        // Keep the file itself newest-first, like `save` does.
        let sorted = entries.enumerated()
            .sorted { lhs, rhs in
                lhs.element.addedAt == rhs.element.addedAt
                    ? lhs.offset < rhs.offset
                    : lhs.element.addedAt > rhs.element.addedAt
            }
            .map(\.element)
        return (sorted, MergeSummary(added: added, merged: merged))
    }

    private static func combine(
        local: VocabularyEntry,
        imported: VocabularyEntry
    ) -> VocabularyEntry {
        let cardSide = imported.activityAt > local.activityAt ? imported : local
        let otherSide = cardSide == imported ? local : imported

        // Distractors describe the card's gloss, so they travel with
        // the card. The other side's set fills in only when the card
        // side has none and both sides gloss the word the same way —
        // distractors for a different gloss could contradict it.
        let llmDistractors: [String]
        if cardSide.llmDistractors.isEmpty,
           local.gloss.vocabularyKey == imported.gloss.vocabularyKey {
            llmDistractors = otherSide.llmDistractors
        } else {
            llmDistractors = cardSide.llmDistractors
        }

        let masteredAt: Date?
        switch (local.masteredAt, imported.masteredAt) {
        case let (l?, i?): masteredAt = min(l, i)
        case let (l?, nil): masteredAt = l
        case let (nil, i?): masteredAt = i
        case (nil, nil): masteredAt = nil
        }

        let lastReviewedAt: Date?
        switch (local.lastReviewedAt, imported.lastReviewedAt) {
        case let (l?, i?): lastReviewedAt = max(l, i)
        case let (l?, nil): lastReviewedAt = l
        case let (nil, i?): lastReviewedAt = i
        case (nil, nil): lastReviewedAt = nil
        }

        return VocabularyEntry(
            word: cardSide.word,
            ipa: cardSide.ipa,
            gloss: cardSide.gloss,
            meanings: cardSide.meanings,
            addedAt: min(local.addedAt, imported.addedAt),
            streak: max(local.streak, imported.streak),
            masteredAt: masteredAt,
            lastReviewedAt: lastReviewedAt,
            llmDistractors: llmDistractors
        )
    }
}
