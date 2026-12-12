import Carbon.HIToolbox
import os

/// System-wide Option+Shift hotkeys through Carbon's
/// `RegisterEventHotKey` (design D-06): they fire no matter which app
/// is frontmost (BEH-21) and, unlike a CGEvent tap, need no permission
/// of their own. One monitor registers every hotkey and dispatches by
/// the id Carbon hands back.
@MainActor
final class HotKeyMonitor {
    /// One Option+Shift+key binding.
    struct HotKey {
        let keyCode: UInt32
        let handler: () -> Void

        init(keyCode: UInt32, handler: @escaping () -> Void) {
            self.keyCode = keyCode
            self.handler = handler
        }
    }

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private let handlers: [UInt32: () -> Void]

    init(hotKeys: [HotKey]) {
        var handlers: [UInt32: () -> Void] = [:]
        for (index, hotKey) in hotKeys.enumerated() {
            handlers[UInt32(index + 1)] = hotKey.handler
        }
        self.handlers = handlers

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        // A C callback cannot capture; `self` travels as userData and
        // the dispatcher target delivers on the main thread.
        let installStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData in
                let notHandled = OSStatus(eventNotHandledErr)
                guard let userData, let event else { return notHandled }
                var hotKeyID = EventHotKeyID()
                let readStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                // An unread id, another app's signature or an unknown
                // id is not ours to swallow: let Carbon pass the event
                // on instead of claiming it handled.
                guard readStatus == noErr, hotKeyID.signature == HotKeyMonitor.signature else {
                    return notHandled
                }
                let monitor = Unmanaged<HotKeyMonitor>
                    .fromOpaque(userData)
                    .takeUnretainedValue()
                return MainActor.assumeIsolated {
                    guard let handler = monitor.handlers[hotKeyID.id] else {
                        return notHandled
                    }
                    handler()
                    return noErr
                }
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        // Registering hotkeys whose events nobody delivers would steal
        // the combinations system-wide while doing nothing — without a
        // handler, register none.
        guard installStatus == noErr else {
            Self.logger.error("Hotkey handler install failed: \(installStatus)")
            return
        }

        for (index, hotKey) in hotKeys.enumerated() {
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            var ref: EventHotKeyRef?
            let registerStatus = RegisterEventHotKey(
                hotKey.keyCode,
                UInt32(optionKey | shiftKey),
                hotKeyID,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if let ref, registerStatus == noErr {
                hotKeyRefs.append(ref)
            } else {
                // A conflict (another app owns the combination) would
                // otherwise leave the hotkey silently dead.
                Self.logger.error(
                    "Hotkey registration failed for key \(hotKey.keyCode): \(registerStatus)"
                )
            }
        }
    }

    deinit {
        for hotKeyRef in hotKeyRefs {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    private static let logger = Logger(subsystem: "EngHelper", category: "hotkey")

    private static let signature: OSType = {
        var value: OSType = 0
        for scalar in "EngH".unicodeScalars {
            value = (value << 8) + OSType(scalar.value)
        }
        return value
    }()
}
