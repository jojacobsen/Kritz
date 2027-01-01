import AppKit
import Carbon.HIToolbox

/// Carbon delivers all registered shortcuts to one dispatcher on the main run loop.
final class GlobalHotKeys {
    private var registrations: [ShortcutAction: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    private let onPress: (ShortcutAction) -> Void
    static let signature = OSType(0x4B525A54) // 'KRZT'

    init(onPress: @escaping (ShortcutAction) -> Void) {
        self.onPress = onPress
    }

    /// Releases the old bindings first. An empty set suspends global keys while recording.
    func setBindings(_ bindings: [ShortcutAction: HotKeyShortcut]) -> Set<ShortcutAction> {
        unregisterAll()
        guard !bindings.isEmpty else { return [] }
        guard eventHandler != nil || installHandler() else { return Set(bindings.keys) }
        var unavailable: Set<ShortcutAction> = []
        for action in ShortcutAction.allCases {
            guard let shortcut = bindings[action] else { continue }
            // A capture shortcut configured before menu-bar mode existed can already
            // use the restore default. Keep capture working; flag restore in Settings.
            if action == .showEditor, let capture = bindings[.newCapture], shortcut.hasSameBinding(as: capture) {
                unavailable.insert(action)
                continue
            }
            let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers, id,
                                             GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref {
                registrations[action] = ref
            } else {
                NSLog("Kritz: could not register %@ (%d)", shortcut.displayString, status)
                unavailable.insert(action)
            }
        }
        return unavailable
    }

    private func installHandler() -> Bool {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var firedID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &firedID)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<GlobalHotKeys>.fromOpaque(userData).takeUnretainedValue()
            guard firedID.signature == GlobalHotKeys.signature, let action = ShortcutAction(rawValue: firedID.id),
                  keys.registrations[action] != nil else { return OSStatus(eventNotHandledErr) }
            keys.onPress(action)
            return noErr
        }, 1, &eventType, userData, &eventHandler)
        guard installStatus == noErr else {
            NSLog("Kritz: could not install hot key handler (%d)", installStatus)
            return false
        }
        return true
    }

    private func unregisterAll() {
        for ref in registrations.values { UnregisterEventHotKey(ref) }
        registrations.removeAll()
    }

    deinit {
        unregisterAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}

/// A recorded keyboard shortcut (virtual key code + modifiers), with persistence and a
/// Mac-style display string. Stored in UserDefaults so it survives relaunches.
struct HotKeyShortcut: Equatable {
    let keyCode: UInt16
    let modifierFlags: NSEvent.ModifierFlags
    /// Glyph/label for the key (e.g. "2", "A", "←"), captured when recorded.
    let keyLabel: String

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifierFlags.contains(.command) { m |= UInt32(cmdKey) }
        if modifierFlags.contains(.shift)   { m |= UInt32(shiftKey) }
        if modifierFlags.contains(.option)  { m |= UInt32(optionKey) }
        if modifierFlags.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    /// e.g. "⇧⌘2". Order matches Apple's menu convention (⌃⌥⇧⌘).
    var displayString: String {
        var s = ""
        if modifierFlags.contains(.control) { s += "⌃" }
        if modifierFlags.contains(.option)  { s += "⌥" }
        if modifierFlags.contains(.shift)   { s += "⇧" }
        if modifierFlags.contains(.command) { s += "⌘" }
        return s + keyLabel
    }

    // MARK: - Build from an event

    /// Builds a shortcut from a key-down event, requiring at least one of ⌘/⌥/⌃ (a bare
    /// key or Shift-only combo is rejected as a global hot key). Returns nil otherwise.
    static func from(event: NSEvent) -> HotKeyShortcut? {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods.contains(.command) || mods.contains(.option) || mods.contains(.control) else {
            return nil
        }
        return HotKeyShortcut(keyCode: event.keyCode, modifierFlags: mods,
                              keyLabel: label(for: event))
    }

    private static func label(for event: NSEvent) -> String {
        if let special = specialKeys[Int(event.keyCode)] { return special }
        let chars = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
        return chars.isEmpty ? "key \(event.keyCode)" : chars.uppercased()
    }

    private static let specialKeys: [Int: String] = [
        kVK_Return: "⏎", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Space: "␣",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_Help: "?⃝",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12",
    ]

    func hasSameBinding(as other: HotKeyShortcut) -> Bool {
        keyCode == other.keyCode && carbonModifiers == other.carbonModifiers
    }
}

enum ShortcutAction: UInt32, CaseIterable {
    case newCapture = 1, showEditor

    private var prefix: String {
        switch self {
        case .newCapture: return "GlobalCaptureHotKey" // keep existing custom and cleared shortcuts
        case .showEditor: return "GlobalShowEditorHotKey"
        }
    }

    func shortcut(in defaults: UserDefaults) -> HotKeyShortcut? {
        guard defaults.bool(forKey: "\(prefix).configured") else {
            return self == .newCapture
                ? HotKeyShortcut(keyCode: UInt16(kVK_ANSI_2), modifierFlags: [.command, .shift], keyLabel: "2")
                : HotKeyShortcut(keyCode: UInt16(kVK_ANSI_1), modifierFlags: [.command, .shift], keyLabel: "1")
        }
        guard let code = UInt16(exactly: defaults.integer(forKey: "\(prefix).keyCode")) else { return nil }
        let flags = UInt(bitPattern: defaults.integer(forKey: "\(prefix).modifiers"))
        return HotKeyShortcut(keyCode: code, modifierFlags: NSEvent.ModifierFlags(rawValue: flags),
                              keyLabel: defaults.string(forKey: "\(prefix).label") ?? "")
    }

    func store(_ shortcut: HotKeyShortcut?, in defaults: UserDefaults) {
        defaults.set(true, forKey: "\(prefix).configured")
        defaults.set(shortcut.map { Int($0.keyCode) } ?? -1, forKey: "\(prefix).keyCode")
        defaults.set(shortcut.map { Int($0.modifierFlags.rawValue) }, forKey: "\(prefix).modifiers")
        defaults.set(shortcut?.keyLabel, forKey: "\(prefix).label")
    }
}
