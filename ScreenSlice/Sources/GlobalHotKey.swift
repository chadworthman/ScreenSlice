import Carbon.HIToolbox

/// System-wide hotkey via Carbon's RegisterEventHotKey — works without
/// Accessibility permission.
@MainActor
final class GlobalHotKey {
    static let keyCode = UInt32(kVK_ANSI_S)
    static let modifiers = UInt32(controlKey | optionKey | cmdKey) // ⌃⌥⌘S

    private nonisolated(unsafe) static var action: (@MainActor () -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func register(_ action: @escaping @MainActor () -> Void) {
        Self.action = action

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            // Carbon delivers hotkey events on the main run loop
            MainActor.assumeIsolated { GlobalHotKey.action?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)

        let id = EventHotKeyID(signature: OSType(0x5353_4C43), id: 1) // 'SSLC'
        let status = RegisterEventHotKey(Self.keyCode, Self.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr { ssLog("Hotkey ⌃⌥⌘S unavailable (status \(status))") }
    }
}
