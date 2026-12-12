import Foundation

/// Keeps active words supplied with generated distractors, in the
/// background and without ever blocking the UI: a freshly saved word
/// gets its three wrong glosses while the user is still reading the
/// card, and `backfill()` tops up words saved before the feature
/// existed. Failures — a thrown generation and a partial set alike —
/// are silent and leave the entry empty, so the next save or launch
/// simply tries again. At most two generations run at once; the rest
/// wait in line, so a launch backfill cannot stampede the CLI.
@MainActor
public final class DistractorCoordinator {
    /// Words topped up per `backfill()` call, so one launch never
    /// burns through a long backlog at once.
    public static let backfillLimit = 10
    /// Generations running at the same time; the rest queue.
    public static let maxConcurrent = 2

    private let store: VocabularyStore
    private let generator: DistractorGenerating
    private let onEntriesChanged: () -> Void
    /// One running generation per word; each task removes itself when
    /// it finishes, successfully or not, and starts the next in line.
    private var running: [String: Task<Void, Never>] = [:]
    private var waiting: [VocabularyEntry] = []

    public init(
        store: VocabularyStore,
        generator: DistractorGenerating,
        onEntriesChanged: @escaping () -> Void = {}
    ) {
        self.store = store
        self.generator = generator
        self.onEntriesChanged = onEntriesChanged
    }

    /// Generates distractors for the word unless it already has a full
    /// set, is mastered (its question never builds), or a request for
    /// it is already running or queued.
    public func ensure(word: String) {
        let key = word.vocabularyKey
        guard running[key] == nil,
              !waiting.contains(where: { $0.word.vocabularyKey == key }),
              let entry = try? store.entries()
                  .first(where: { $0.word.vocabularyKey == key }),
              needsDistractors(entry)
        else { return }

        if running.count < Self.maxConcurrent {
            start(entry)
        } else {
            waiting.append(entry)
        }
    }

    /// Tops up the newest active words that lack a full set, up to
    /// `backfillLimit` per call.
    public func backfill() {
        guard let entries = try? store.entries() else { return }
        let missing = entries
            .filter(needsDistractors)
            .prefix(Self.backfillLimit)
        for entry in missing {
            ensure(word: entry.word)
        }
    }

    /// Awaits every generation that is currently running or queued.
    /// Tests need the determinism; the app never has to call it.
    public func waitForIdle() async {
        while let task = running.values.first {
            await task.value
        }
    }

    /// A partial set counts as missing: the quiz needs all three, and
    /// a persisted partial set would otherwise never be topped up.
    private func needsDistractors(_ entry: VocabularyEntry) -> Bool {
        !entry.isMastered && entry.llmDistractors.count < DistractorPrompt.count
    }

    private func start(_ entry: VocabularyEntry) {
        let key = entry.word.vocabularyKey
        running[key] = Task {
            await generate(for: entry)
            running[key] = nil
            startNextWaiting()
        }
    }

    private func startNextWaiting() {
        while running.count < Self.maxConcurrent, !waiting.isEmpty {
            let entry = waiting.removeFirst()
            guard running[entry.word.vocabularyKey] == nil else { continue }
            start(entry)
        }
    }

    private func generate(for entry: VocabularyEntry) async {
        guard let distractors = try? await generator.distractors(
            word: entry.word,
            gloss: entry.gloss
        ), distractors.count >= DistractorPrompt.count else { return }

        // Re-check on the fresh entry before writing: while the
        // request was in flight an import may have filled the set, or
        // replaced the gloss — and distractors generated against the
        // old gloss could contradict (or equal) the new one.
        guard let fresh = try? store.entries()
            .first(where: { $0.word.vocabularyKey == entry.word.vocabularyKey }),
            needsDistractors(fresh),
            fresh.gloss.vocabularyKey == entry.gloss.vocabularyKey
        else { return }

        let updated = try? store.update(word: entry.word) { current in
            current.gloss.vocabularyKey == entry.gloss.vocabularyKey
                ? current.withLLMDistractors(distractors)
                : current
        }
        if updated != nil {
            onEntriesChanged()
        }
    }
}
