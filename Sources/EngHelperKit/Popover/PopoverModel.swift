import Combine
import Foundation

/// The popover's state machine (design D-04, D-15, D-17, D-18).
///
/// One lookup phase — idle, loading, card or a one-line error — plus
/// the independent sentences text and the saved list. The save happens
/// inside the single transition that presents a fresh card, so a
/// failed lookup cannot write; a saved entry reopens its card with no
/// transport call.
@MainActor
public final class PopoverModel: ObservableObject {
    public enum Phase: Equatable, Sendable {
        case idle
        case loading
        case card(WordCard)
        case error(String)
    }

    /// What the Option+Shift+D path captured from the frontmost app
    /// (BEH-20, BEH-22, design D-07, D-08).
    public enum HotkeyCapture: Equatable, Sendable {
        case selection(String)
        case empty
        case accessibilityMissing
    }

    /// Which tab the popover shows. Lives here, not in the view: with
    /// Command Line Tools only, SwiftUI's `@State` macro cannot load,
    /// and the hotkey path needs to force the Words tab anyway.
    public enum Zone: Equatable, Sendable {
        case words
        case review
    }

    @Published public var zone = Zone.words
    @Published public var input = ""
    @Published public var sentencesText = ""
    @Published public private(set) var phase = Phase.idle
    @Published public private(set) var entries: [VocabularyEntry] = []
    @Published public private(set) var showAccessibilityHint = false
    /// One line about the last export/import; lives in the model
    /// because opening a save panel closes the transient popover.
    @Published public private(set) var transferMessage: String?
    /// True once an open popover has actually rendered the message, so
    /// the clear-on-close below cannot race the panel's own close.
    private var transferMessageDisplayed = false
    /// Fires with the saved word after every successful lookup save —
    /// the distractor generation hook. Set by the app, not the views.
    public var onEntrySaved: ((String) -> Void)?

    private let service: VocabularyService
    private let store: VocabularyStore
    private let speaker: Speaking?
    // Only the newest lookup may write `phase`; a tap on a saved row
    // also invalidates anything still in flight.
    private var lookupGeneration = 0

    public init(lookup: WordLookup, store: VocabularyStore, speaker: Speaking? = nil) {
        self.service = VocabularyService(lookup: lookup, store: store)
        self.store = store
        self.speaker = speaker
        refreshEntries()
    }

    /// Enter in the word field: look the typed word up and save it
    /// (BEH-16). Blank input does nothing.
    public func submit() async {
        await lookUp(input)
    }

    public func lookUp(_ word: String) async {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }

        lookupGeneration += 1
        let generation = lookupGeneration

        zone = .words
        phase = .loading
        do {
            let card = try await service.addWord(word)
            refreshEntries()
            // The save happened whether or not this lookup is still
            // the newest, so the hook fires before the staleness guard.
            onEntrySaved?(card.word)
            guard generation == lookupGeneration else { return }
            present(card)
        } catch is CancellationError {
            guard generation == lookupGeneration else { return }
            phase = .idle
        } catch {
            guard generation == lookupGeneration else { return }
            phase = .error(Self.message(for: error, word: word))
        }
    }

    /// Option+Shift+D: look the captured selection up (BEH-20), or
    /// present an empty, focused field with no lookup when nothing
    /// was selected (BEH-22). A missing Accessibility grant adds the
    /// one-line hint (design D-08) and otherwise behaves like an
    /// empty capture; the hint clears on the next successful capture.
    public func handleHotkey(_ capture: HotkeyCapture) async {
        switch capture {
        case .accessibilityMissing:
            showAccessibilityHint = true
            clearForTyping()
        case .empty:
            showAccessibilityHint = false
            clearForTyping()
        case let .selection(text):
            let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
            showAccessibilityHint = false
            guard !word.isEmpty else {
                clearForTyping()
                return
            }
            input = word
            await lookUp(word)
        }
    }

    /// Empty field, idle phase; also invalidates anything still in
    /// flight so a stale card cannot repaint over the fresh field.
    /// The field (and the Accessibility hint) live on the Words tab,
    /// so the hotkey path must land there even with nothing captured.
    private func clearForTyping() {
        lookupGeneration += 1
        zone = .words
        input = ""
        phase = .idle
    }

    /// The popover closed: a lookup still in flight must not present
    /// — and speak (BEH-24) — into a hidden app. A pending spinner
    /// resets so the next open starts clean; the word stays saved
    /// either way.
    public func popoverClosed() {
        lookupGeneration += 1
        if phase == .loading {
            phase = .idle
        }
        // The message clears after the user had one full open to read
        // it — never on the close an export/import panel causes,
        // whatever order that close and the result arrive in.
        if transferMessageDisplayed {
            transferMessage = nil
            transferMessageDisplayed = false
        }
    }

    /// The popover rendered its bottom row: whatever transfer message
    /// is up now has been seen and may clear on the next close.
    public func popoverDidDisplay() {
        transferMessageDisplayed = transferMessage != nil
    }

    /// A tap on a saved row: reopen the stored card — no lookup, no
    /// save, no network (BEH-19).
    public func show(_ entry: VocabularyEntry) {
        lookupGeneration += 1
        present(entry.card)
    }

    /// The single transition that presents a card. It speaks the word
    /// exactly once per presentation (BEH-24, design D-12) — view
    /// re-renders never pass through here, so they cannot repeat it.
    private func present(_ card: WordCard) {
        phase = .card(card)
        speaker?.speak(card.word)
    }

    /// The card's ↻ button: speak the shown word again, once per
    /// press (BEH-25, design D-12).
    public func replay() {
        guard case let .card(card) = phase else { return }
        speaker?.speak(card.word)
    }

    /// "Read aloud" in the sentences zone: split the pasted text and
    /// speak it sentence after sentence to the end (BEH-26, design
    /// D-13). This path never reaches the store.
    public func readSentencesAloud() {
        speak(text: sentencesText)
    }

    /// Option+Shift+S: read the captured selection aloud right where
    /// the user is — no popover, no lookup, no save.
    public func speakSelection(_ text: String) {
        speak(text: text)
    }

    /// Speech input is bounded: splitting runs on the main actor, and
    /// the Services item puts a Select-All over a book-length document
    /// one click away. Ten thousand characters is already ten-plus
    /// minutes of listening; a mid-sentence cut at the cap is fine for
    /// a safety valve.
    public static let maxSpokenCharacters = 10_000

    private func speak(text: String) {
        let sentences = SentenceSplitter.split(String(text.prefix(Self.maxSpokenCharacters)))
        guard !sentences.isEmpty else { return }
        speaker?.speakSequence(sentences)
    }

    /// Reloads the saved list from disk, newest first.
    public func refreshEntries() {
        entries = (try? store.entries()) ?? []
    }

    /// "Export Vocabulary…": writes the whole vocabulary to the chosen
    /// file. The result is one short line either way (design D-18).
    public func exportVocabulary(to url: URL) {
        do {
            let count = try store.exportCopy(to: url)
            transferMessage = "Exported \(count) word\(count == 1 ? "" : "s")"
        } catch {
            transferMessage = "Export failed"
        }
        transferMessageDisplayed = false
    }

    /// "Import & Merge…": merges another vocabulary file into this one
    /// (rules in `VocabularyMerge`) and reloads the list. A file that
    /// does not decode changes nothing.
    public func importVocabulary(from url: URL) {
        do {
            let summary = try store.importMerge(from: url)
            refreshEntries()
            transferMessage = "Imported \(summary.added) new, merged \(summary.merged)"
        } catch {
            transferMessage = "Import failed — not a vocabulary file?"
        }
        transferMessageDisplayed = false
    }

    /// One short line per failure (design D-18).
    static func message(for error: Error, word: String) -> String {
        switch error {
        case LookupError.offline:
            return "No network — try again"
        case let LookupError.notFound(word):
            return "No dictionary entry for “\(word)”"
        case LookupError.badResponse:
            return "Unexpected dictionary reply — try again"
        default:
            return "Could not save “\(word)”"
        }
    }
}
