import AppKit
import EngHelperKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController?
    private var model: PopoverModel?
    private var quiz: QuizModel?
    private var hotKeyMonitor: HotKeyMonitor?
    private var reminderCoordinator: ReviewReminderCoordinator?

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
            hotKeyMonitor = HotKeyMonitor { [weak self] in
                self?.handleHotkey()
            }
            setUpReviewReminders(store: store)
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
    private func handleHotkey() {
        guard let model, let statusItemController else { return }
        let capture = SelectionReader.capture()
        statusItemController.show()
        Task { await model.handleHotkey(capture) }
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
