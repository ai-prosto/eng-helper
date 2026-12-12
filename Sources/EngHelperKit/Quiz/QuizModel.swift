import Combine
import Foundation

/// The review quiz's state machine, mirroring `PopoverModel`'s shape:
/// the session lives here, not in a view, so the transient popover can
/// close and reopen without losing the run.
///
/// Every answer is persisted immediately through the store — correct
/// bumps the streak (mastering the word at five), wrong resets it, and
/// the answer date is always recorded — so a session interrupted
/// halfway keeps the progress of the questions already answered.
@MainActor
public final class QuizModel: ObservableObject {
    public enum Phase: Equatable, Sendable {
        case idle
        /// Too few words for four distinct glosses per question.
        case unavailable
        case question(QuizQuestion, index: Int, total: Int)
        case answered(QuizQuestion, index: Int, total: Int, picked: Int)
        case summary(correct: Int, wrong: Int, newlyMastered: [String])
    }

    @Published public private(set) var phase = Phase.idle
    /// True while the last answer could not be written to disk — the
    /// session keeps going, but the UI must say the progress was not
    /// saved instead of silently pretending it was.
    @Published public private(set) var saveFailed = false

    private let store: VocabularyStore
    private let speaker: Speaking?
    private let onEntriesChanged: () -> Void
    private let now: () -> Date
    private var rng: any RandomNumberGenerator

    private var questions: [QuizQuestion] = []
    private var correctCount = 0
    private var wrongCount = 0
    private var newlyMastered: [String] = []

    public init(
        store: VocabularyStore,
        speaker: Speaking? = nil,
        onEntriesChanged: @escaping () -> Void = {},
        now: @escaping () -> Date = Date.init,
        rng: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.store = store
        self.speaker = speaker
        self.onEntriesChanged = onEntriesChanged
        self.now = now
        self.rng = rng
    }

    /// Builds a fresh session from the saved words. With no buildable
    /// question the phase turns `.unavailable` and nothing starts.
    public func start() {
        let entries = (try? store.entries()) ?? []
        var generator = AnyGenerator(base: rng)
        questions = QuizEngine.build(from: entries, using: &generator)
        rng = generator.base

        guard !questions.isEmpty else {
            phase = .unavailable
            return
        }
        correctCount = 0
        wrongCount = 0
        newlyMastered = []
        saveFailed = false
        present(0)
    }

    /// One tap on an option: records the answer, persists the new
    /// review state and shows the feedback.
    public func answer(_ picked: Int) {
        guard case let .question(question, index, total) = phase,
              question.options.indices.contains(picked) else { return }

        let correct = picked == question.correctIndex
        if correct {
            correctCount += 1
        } else {
            wrongCount += 1
        }

        do {
            var wasMastered = false
            let updated = try store.update(word: question.word) { entry in
                wasMastered = entry.isMastered
                return entry.answering(correct: correct, at: now())
            }
            saveFailed = false
            if let updated, correct, updated.isMastered, !wasMastered {
                newlyMastered.append(updated.word)
            }
        } catch {
            saveFailed = true
        }
        onEntriesChanged()

        phase = .answered(question, index: index, total: total, picked: picked)
    }

    /// After the feedback: the next question, or the session summary.
    public func next() {
        guard case let .answered(_, index, _, _) = phase else { return }
        let nextIndex = index + 1
        if nextIndex < questions.count {
            present(nextIndex)
        } else {
            phase = .summary(
                correct: correctCount,
                wrong: wrongCount,
                newlyMastered: newlyMastered
            )
        }
    }

    /// Leaves the summary (or an abandoned session) back at idle.
    public func finish() {
        questions = []
        phase = .idle
    }

    /// The question's 🔊 button: speak the quizzed word again.
    public func replay() {
        switch phase {
        case let .question(question, _, _), let .answered(question, _, _, _):
            speaker?.speak(question.word)
        default:
            break
        }
    }

    /// The single transition that shows a question; like a card
    /// presentation, it speaks the word exactly once (design D-12).
    private func present(_ index: Int) {
        let question = questions[index]
        phase = .question(question, index: index, total: questions.count)
        speaker?.speak(question.word)
    }
}

/// `QuizEngine.build` takes `some RandomNumberGenerator`; this adapts
/// the model's stored existential to it and carries mutations back.
private struct AnyGenerator: RandomNumberGenerator {
    var base: any RandomNumberGenerator

    mutating func next() -> UInt64 {
        base.next()
    }
}
