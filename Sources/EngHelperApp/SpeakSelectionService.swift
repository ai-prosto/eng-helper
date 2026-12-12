import AppKit

/// The "Speak with EngHelper" Services menu item: any app's right-click
/// menu (or the application menu's Services submenu) can send the
/// current selection here. The text arrives on the pasteboard from the
/// system itself, so this path needs no Accessibility grant — unlike
/// the `⌥⇧S` hotkey, which must read the selection out of the
/// frontmost app.
///
/// The `speakSelection` name is wired to this method by `NSMessage` in
/// the bundle's `NSServices` entry (see Scripts/make-app.sh).
@MainActor
final class SpeakSelectionService: NSObject {
    private let speak: @MainActor (String) -> Void

    init(speak: @escaping @MainActor (String) -> Void) {
        self.speak = speak
    }

    @objc func speakSelection(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        // Blank text is the model's case to ignore. A pasteboard with
        // no string at all (an image selection, a failed promise) must
        // not fail in silence — that reads as a broken menu item, the
        // same reasoning as the hotkey's beep on an empty capture.
        guard let text = pasteboard.string(forType: .string) else {
            NSSound.beep()
            return
        }
        speak(text)
    }
}
