import Foundation

/// Persists saved words as a pretty-printed JSON array in
/// `vocabulary.json` inside the given folder, creating the folder on
/// the first save. Entries are kept newest-first, one per word
/// matched ignoring case; a duplicate save keeps the original entry
/// and its first date.
public struct VocabularyStore: Sendable {
    public static let fileName = "vocabulary.json"

    public let fileURL: URL

    public init(folderURL: URL) {
        self.fileURL = folderURL.appendingPathComponent(Self.fileName)
    }

    /// All saved entries, newest first.
    public func entries() throws -> [VocabularyEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        let stored = try Self.decoder.decode([VocabularyEntry].self, from: data)
        // The file keeps insertion order, but `save(_:at:)` accepts any
        // date, so order by date here; file position breaks ties.
        return stored.enumerated()
            .sorted { lhs, rhs in
                lhs.element.addedAt == rhs.element.addedAt
                    ? lhs.offset < rhs.offset
                    : lhs.element.addedAt > rhs.element.addedAt
            }
            .map(\.element)
    }

    /// Saves the card unless the word is already present (compared
    /// ignoring case), and returns the entry that now represents it.
    @discardableResult
    public func save(_ card: WordCard, at date: Date = Date()) throws -> VocabularyEntry {
        var entries = try entries()
        if let existing = entries.first(where: {
            $0.word.caseInsensitiveCompare(card.word) == .orderedSame
        }) {
            return existing
        }

        let entry = VocabularyEntry(card: card, addedAt: date)
        entries.insert(entry, at: 0)
        try write(entries)
        return entry
    }

    /// Rewrites the entry whose word matches (ignoring case) with the
    /// transformed copy, keeping its position, and returns it; an
    /// unknown word changes nothing and returns nil. This is the quiz's
    /// write path — the word and the added date stay as they were.
    @discardableResult
    public func update(
        word: String,
        transform: (VocabularyEntry) -> VocabularyEntry
    ) throws -> VocabularyEntry? {
        var entries = try entries()
        guard let index = entries.firstIndex(where: {
            $0.word.caseInsensitiveCompare(word) == .orderedSame
        }) else {
            return nil
        }
        let updated = transform(entries[index])
        entries[index] = updated
        try write(entries)
        return updated
    }

    /// Reads another vocabulary file and merges it in (rules in
    /// `VocabularyMerge`). A file that does not decode throws before
    /// anything is written.
    public func importMerge(from url: URL) throws -> MergeSummary {
        let data = try Data(contentsOf: url)
        let imported = try Self.decoder.decode([VocabularyEntry].self, from: data)
        let (merged, summary) = VocabularyMerge.merge(local: try entries(), imported: imported)
        try write(merged)
        return summary
    }

    /// Writes the whole vocabulary to the given URL in the store's own
    /// format — the exported file is a valid import on any machine —
    /// and returns how many entries it wrote. Decoding first means a
    /// corrupt store fails the export instead of copying garbage.
    @discardableResult
    public func exportCopy(to url: URL) throws -> Int {
        let entries = try entries()
        let data = try Self.encoder.encode(entries)
        try data.write(to: url, options: .atomic)
        return entries.count
    }

    private func write(_ entries: [VocabularyEntry]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try Self.encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
