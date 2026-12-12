import Foundation

/// Keeps active words supplied with generated distractors, in the
/// background and without ever blocking the UI: a freshly saved word
/// gets its three wrong glosses while the user is still reading the
/// card, and `backfill()` tops up words saved before the feature
/// existed. Failures are silent — the next save or launch simply
/// tries again.
@MainActor
public final class DistractorCoordinator {
    /// Words topped up per `backfill()` call, so one launch never
    /// burns through a long backlog at once.
    public static let backfillLimit = 10

    private let store: VocabularyStore
    private let generator: DistractorGenerating
    private let onEntriesChanged: () -> Void
    /// One running generation per word; each task removes itself when
    /// it finishes, successfully or not.
    private var running: [String: Task<Void, Never>] = [:]

    public init(
        store: VocabularyStore,
        generator: DistractorGenerating,
        onEntriesChanged: @escaping () -> Void = {}
    ) {
        self.store = store
        self.generator = generator
        self.onEntriesChanged = onEntriesChanged
    }

    /// Generates distractors for the word unless it already has some,
    /// is mastered (its question never builds), or a request for it is
    /// already running.
    public func ensure(word: String) {
        let key = word.vocabularyKey
        guard running[key] == nil,
              let entry = try? store.entries()
                  .first(where: { $0.word.vocabularyKey == key }),
              !entry.isMastered,
              entry.llmDistractors.isEmpty
        else { return }

        running[key] = Task {
            await generate(for: entry)
            running[key] = nil
        }
    }

    /// Tops up the newest active words that have no distractors yet,
    /// up to `backfillLimit` per call.
    public func backfill() {
        guard let entries = try? store.entries() else { return }
        let missing = entries
            .filter { !$0.isMastered && $0.llmDistractors.isEmpty }
            .prefix(Self.backfillLimit)
        for entry in missing {
            ensure(word: entry.word)
        }
    }

    /// Awaits every generation that is currently running. Tests need
    /// the determinism; the app never has to call it.
    public func waitForIdle() async {
        while let task = running.values.first {
            await task.value
        }
    }

    private func generate(for entry: VocabularyEntry) async {
        guard let distractors = try? await generator.distractors(
            word: entry.word,
            gloss: entry.gloss
        ), !distractors.isEmpty else { return }

        let updated = try? store.update(word: entry.word) { current in
            // Re-check on the fresh entry: an import may have filled
            // the distractors while this request was in flight.
            current.llmDistractors.isEmpty
                ? current.withLLMDistractors(distractors)
                : current
        }
        if updated != nil {
            onEntriesChanged()
        }
    }
}
