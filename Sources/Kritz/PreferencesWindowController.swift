import AppKit
import Carbon.HIToolbox

extension UserDefaults {
    var menuBarModeEnabled: Bool {
        get { bool(forKey: "MenuBarModeEnabled") }
        set { set(newValue, forKey: "MenuBarModeEnabled") }
    }

    var hasRequestedScreenRecording: Bool {
        get { bool(forKey: "HasRequestedScreenRecording") }
        set { set(newValue, forKey: "HasRequestedScreenRecording") }
    }
}

enum ScreenRecordingAccess {
    case notRequested, needsSystemSettings, granted
}

final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    var onModeChange: ((Bool) -> Void)?
    var onUpdateHotKeys: ((_ suspended: Bool) -> Void)?
    var onRequestScreenAccess: (() -> Void)?
    var screenAccess: ScreenRecordingAccess = .granted {
        didSet { if screenAccess != oldValue { updatePermissionControls() } }
    }
    var unavailableShortcuts: Set<ShortcutAction> = [] { didSet { updateControls() } }

    private let defaults: UserDefaults
    private let modeButton = NSButton(checkboxWithTitle: L("Run Kritz in the menu bar"), target: nil, action: nil)
    private var recordButtons: [ShortcutAction: NSButton] = [:]
    private var clearButtons: [ShortcutAction: NSButton] = [:]
    private var recording: ShortcutAction?
    private var monitor: Any?
    private let permissionSection = NSStackView()
    private let permissionMessage = NSTextField(wrappingLabelWithString: "")
    private let permissionButton = NSButton()

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Settings")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        modeButton.target = self
        modeButton.action = #selector(toggleMode(_:))

        func row(_ action: ShortcutAction, _ title: String) -> [NSView] {
            let record = NSButton(title: L("Click to record shortcut"), target: self, action: #selector(recordShortcut(_:)))
            let clear = NSButton(title: L("Clear"), target: self, action: #selector(clearShortcut(_:)))
            record.tag = Int(action.rawValue)
            clear.tag = record.tag
            record.setAccessibilityLabel(title)
            record.widthAnchor.constraint(greaterThanOrEqualToConstant: max(150, record.fittingSize.width)).isActive = true
            recordButtons[action] = record
            clearButtons[action] = clear
            return [NSTextField(labelWithString: title), record, clear]
        }
        let grid = NSGridView(views: [row(.newCapture, L("Global capture shortcut:")),
                                      row(.showEditor, L("Show Editor shortcut:"))])
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill

        let hint = NSTextField(wrappingLabelWithString:
            L("Kritz stays in the menu bar. The Dock icon appears only while the editor is visible."))
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        let width = max(440, grid.fittingSize.width, modeButton.fittingSize.width)
        hint.preferredMaxLayoutWidth = width
        hint.widthAnchor.constraint(equalToConstant: width).isActive = true

        permissionMessage.preferredMaxLayoutWidth = width
        permissionMessage.widthAnchor.constraint(equalToConstant: width).isActive = true
        permissionSection.orientation = .vertical
        permissionSection.alignment = .leading
        permissionSection.spacing = 6
        permissionSection.addArrangedSubview(permissionMessage)
        permissionSection.addArrangedSubview(permissionButton)
        permissionSection.isHidden = true
        permissionButton.bezelStyle = .rounded
        permissionButton.target = self
        permissionButton.action = #selector(screenRecordingAction(_:))

        let stack = NSStackView(views: [modeButton, hint, grid, permissionSection])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(20, after: hint)
        stack.setCustomSpacing(20, after: grid)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        updateControls()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func updatePermissionControls() {
        switch screenAccess {
        case .notRequested:
            permissionMessage.stringValue = L("Kritz needs Screen Recording permission")
            permissionButton.title = L("Request Screen Recording…")
        case .needsSystemSettings:
            permissionMessage.stringValue = L("To capture your screen, enable Kritz under System Settings → Privacy & Security → Screen Recording, then try again.")
            permissionButton.title = L("Open System Settings")
        case .granted:
            break
        }
        permissionSection.isHidden = screenAccess == .granted
        if let window, let content = window.contentView { window.setContentSize(content.fittingSize) }
    }

    @objc private func screenRecordingAction(_ sender: NSButton) {
        switch screenAccess {
        case .notRequested:
            onRequestScreenAccess?()
        case .needsSystemSettings:
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
            if !NSWorkspace.shared.open(url) {
                NSLog("Kritz: could not open Screen Recording settings at %@", url.absoluteString)
                NSSound.beep() // the panel also shows the manual path
            }
        case .granted:
            break
        }
    }

    private func updateControls() {
        modeButton.state = defaults.menuBarModeEnabled ? .on : .off
        for (action, button) in recordButtons {
            let shortcut = action.shortcut(in: defaults)
            button.title = recording == action ? L("Type shortcut…") : shortcut?.displayString ?? L("Click to record shortcut")
            button.isEnabled = action == .newCapture || defaults.menuBarModeEnabled
            let warning = unavailableShortcuts.contains(action) ? L("Shortcut unavailable. Choose a different key combination.") : nil
            button.image = warning.flatMap { NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: $0) }
            button.imagePosition = .imageLeading
            button.toolTip = warning
            clearButtons[action]?.isEnabled = button.isEnabled && shortcut != nil
        }
    }

    @objc private func toggleMode(_ sender: NSButton) {
        let enabled = sender.state == .on
        if recording != nil { finishRecording() }
        onModeChange?(enabled)
        updateControls()
    }

    @objc private func recordShortcut(_ sender: NSButton) {
        guard let action = ShortcutAction(rawValue: UInt32(sender.tag)) else { return }
        if action == recording { finishRecording(); return }
        recording = action
        updateControls()
        guard monitor == nil else { return }
        // Otherwise Carbon can intercept an existing binding before the recorder sees it.
        onUpdateHotKeys?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, let action = self.recording else { return event }
            switch Int(event.keyCode) {
            case kVK_Escape: self.finishRecording()
            case kVK_Delete, kVK_ForwardDelete: self.assign(nil, to: action)
            default:
                if let shortcut = HotKeyShortcut.from(event: event) {
                    self.assign(shortcut, to: action)
                } else {
                    NSSound.beep()
                }
            }
            return nil
        }
    }

    @objc private func clearShortcut(_ sender: NSButton) {
        guard let action = ShortcutAction(rawValue: UInt32(sender.tag)) else { return }
        assign(nil, to: action)
    }

    private func assign(_ shortcut: HotKeyShortcut?, to action: ShortcutAction) {
        let other: ShortcutAction = action == .newCapture ? .showEditor : .newCapture
        if defaults.menuBarModeEnabled, let shortcut, let otherShortcut = other.shortcut(in: defaults),
           shortcut.hasSameBinding(as: otherShortcut) {
            finishRecording()
            showShortcutError()
            return
        }
        let previous = action.shortcut(in: defaults)
        action.store(shortcut, in: defaults)
        finishRecording()
        if unavailableShortcuts.contains(action) {
            action.store(previous, in: defaults)
            onUpdateHotKeys?(false)
            showShortcutError()
        }
    }

    private func showShortcutError() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L("Shortcut unavailable. Choose a different key combination.")
        alert.beginSheetModal(for: window)
    }

    private func finishRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        onUpdateHotKeys?(false)
        updateControls()
    }

    func windowDidResignKey(_ notification: Notification) {
        if recording != nil { finishRecording() }
    }
}
