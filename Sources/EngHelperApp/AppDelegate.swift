import AppKit
import Carbon.HIToolbox
import EngHelperKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController?
    private var model: PopoverModel?
    private var quiz: QuizModel?
    private var hotKeyMonitor: HotKeyMonitor?
    private var reminderCoordinator: ReviewReminderCoordinator?
    private var distractorCoordinator: DistractorCoordinator?
    // `NSApp.servicesProvider` does not retain its provider.
    private var speakService: SpeakSelectionService?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The notification delegate must be in place before launching
        // finishes, or a tap that launches the app can be dropped. The
        // center traps without a real bundle (bare `swift run`).
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let folder = try StoragePaths.vocabularyFolder()
            let store = VocabularyStore(folderURL: folder)
            // One speaker for both models: a new request stops whatever
            // is still being spoken.
            let speaker = SystemSpeaker()
            let model = PopoverModel(
                lookup: WordLookup(),
                store: store,
                speaker: speaker
            )
            let quiz = QuizModel(
                store: store,
                speaker: speaker,
                onEntriesChanged: { [weak model] in model?.refreshEntries() }
            )
            self.model = model
            self.quiz = quiz
            statusItemController = StatusItemController(model: model, quiz: quiz)
            hotKeyMonitor = HotKeyMonitor(hotKeys: [
                HotKeyMonitor.HotKey(keyCode: UInt32(kVK_ANSI_D)) { [weak self] in
                    self?.handleLookupHotkey()
                },
                HotKeyMonitor.HotKey(keyCode: UInt32(kVK_ANSI_S)) { [weak self] in
                    self?.handleSpeakHotkey()
                },
            ])
            setUpSpeakService(model: model)
            setUpReviewReminders(store: store)
            setUpDistractors(store: store, model: model)
        } catch {
            // An .accessory app is never active at launch; without
            // this the alert can open behind other apps.
            NSApp.activate()
            NSApp.presentError(error)
            NSApp.terminate(nil)
        }
    }

    /// Option+Shift+D (BEH-20, BEH-21): the selection is read before
    /// the popover opens — it belongs to the app that is frontmost at
    /// the keystroke, and `show()` activates EngHelper.
    private func handleLookupHotkey() {
        guard let model, let statusItemController else { return }
        let capture = SelectionReader.capture()
        statusItemController.show()
        Task { await model.handleHotkey(capture) }
    }

    /// Option+Shift+S: speak the selection where the user is — the
    /// popover stays closed and the frontmost app keeps focus. With
    /// nothing selected there is nothing to speak; a missing
    /// Accessibility grant opens the popover with its one-line hint,
    /// or the failure would be silent.
    private func handleSpeakHotkey() {
        guard let model, let statusItemController else { return }
        switch SelectionReader.capture() {
        case let .selection(text):
            model.speakSelection(text)
        case .empty:
            // An empty capture is also what a blocked synthetic copy
            // yields, so silence would look like a dead hotkey: one
            // beep says "heard you, got no text".
            NSSound.beep()
        case .accessibilityMissing:
            statusItemController.show()
            Task { await model.handleHotkey(.accessibilityMissing) }
        }
    }

    /// The "Speak with EngHelper" Services item: the same speech path
    /// as `⌥⇧S`, but the system hands the selection over itself, so it
    /// works without the Accessibility grant. The menu item exists only
    /// when the `NSServices` entry of the real bundle is registered;
    /// setting the provider without one is harmless.
    private func setUpSpeakService(model: PopoverModel) {
        let service = SpeakSelectionService { [weak model] text in
            model?.speakSelection(text)
        }
        speakService = service
        NSApp.servicesProvider = service
        // Refreshing the system's services cache matters only where an
        // NSServices entry exists — a bare `swift run` binary has none,
        // so it should not flush the cache on every start.
        if Bundle.main.bundleIdentifier != nil {
            NSUpdateDynamicServices()
        }
    }

    /// Review reminders need `UNUserNotificationCenter`, which traps
    /// without a real bundle — so a bare `swift run` binary simply has
    /// no notifications, while the `make-app.sh` bundle does. The
    /// pending reminder re-aims on every event that can change the
    /// vocabulary: launch, popover close, a notification firing.
    private func setUpReviewReminders(store: VocabularyStore) {
        guard Bundle.main.bundleIdentifier != nil else { return }

        let reminder = UserNotificationReminder()
        let coordinator = ReviewReminderCoordinator(store: store, reminder: reminder)
        reminderCoordinator = coordinator

        statusItemController?.onPopoverClosed = { [weak coordinator] in
            coordinator?.refresh()
        }
        // The first schedule waits for the authorization decision:
        // scheduling while the dialog is still up fails silently.
        reminder.requestAuthorization { [weak coordinator] in
            coordinator?.refresh()
        }
    }

    /// Quiz distractors from the Claude Code CLI (roadmap item 7): a
    /// saved word gets its wrong glosses generated in the background,
    /// and a launch tops up words that have none. The CLI check spawns
    /// a login shell, so it runs off the launch path; without the CLI
    /// the feature stays off. A fresh set can make the quiz buildable,
    /// so the reminder re-aims too.
    private func setUpDistractors(store: VocabularyStore, model: PopoverModel) {
        Task { [weak self] in
            let generator = await Task.detached {
                ClaudeCLIDistractorGenerator()
            }.value
            guard let self, let generator else { return }

            let coordinator = DistractorCoordinator(
                store: store,
                generator: generator,
                onEntriesChanged: { [weak self, weak model] in
                    model?.refreshEntries()
                    self?.reminderCoordinator?.refresh()
                }
            )
            self.distractorCoordinator = coordinator
            model.onEntrySaved = { [weak coordinator] word in
                coordinator?.ensure(word: word)
            }
            coordinator.backfill()
        }
    }

    /// A tap on the reminder: open the popover on the Review tab with
    /// a session running (unless one already is).
    private func openReview() {
        guard let model, let quiz, let statusItemController else { return }
        model.zone = .review
        switch quiz.phase {
        case .question, .answered:
            break // keep the session that is already underway
        default:
            quiz.start()
        }
        statusItemController.show()
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // The menu bar app is always "running", so without this the
        // banner would be suppressed; firing also means it is time to
        // aim the next reminder.
        completionHandler([.banner, .sound])
        Task { @MainActor [weak self] in
            self?.reminderCoordinator?.refresh()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // The handler must run whatever happens to self, or the system
        // flags the app and may throttle its notifications.
        completionHandler()
        Task { @MainActor [weak self] in
            self?.openReview()
            self?.reminderCoordinator?.refresh()
        }
    }
}
