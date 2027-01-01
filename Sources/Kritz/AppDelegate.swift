import AppKit
import Sparkle
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {

    /// Kritz keeps a single editor window and reuses it for every capture, so a run of
    /// screenshots doesn't pile up (or need closing) one window at a time.
    private var editor: EditorWindowController?
    private let capture = CaptureController()
    private var updaterController: SPUStandardUpdaterController?   // Sparkle auto-updater
    private lazy var globalHotKeys = GlobalHotKeys { [weak self] action in
        switch action {
        case .newCapture: self?.newScreenshot(nil)
        case .showEditor: self?.showEditor(nil)
        }
    }
    private var unavailableShortcuts: Set<ShortcutAction> = []
    private(set) var statusItem: NSStatusItem?
    private var preferencesWC: PreferencesWindowController?
    private var isCapturing = false
    private let defaults: UserDefaults
    private let preflightScreenAccess: () -> Bool
    private let requestScreenAccess: () -> Bool
    private var isRequestingScreenAccess = false
    private var finishedLaunching = false
    private var revealAfterLaunch = false

    static let timerPresets = [3, 5, 10]

    init(defaults: UserDefaults = .standard, preflightScreenAccess: @escaping () -> Bool = CGPreflightScreenCaptureAccess,
         requestScreenAccess: @escaping () -> Bool = CGRequestScreenCaptureAccess) {
        self.defaults = defaults
        self.preflightScreenAccess = preflightScreenAccess
        self.requestScreenAccess = requestScreenAccess
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        if let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String, !feed.isEmpty {
            // Sparkle: starts the updater, which checks for updates on its schedule
            // (SUEnableAutomaticChecks / SUScheduledCheckInterval in Info.plist).
            updaterController = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
        updateStatusItem()
        registerGlobalHotKeys()
        if !defaults.menuBarModeEnabled {
            NSApp.activate(ignoringOtherApps: true)
            startCapture(after: 0)
        }
        finishedLaunching = true
        if revealAfterLaunch { revealRunningInstance() }
    }

    @objc func checkForUpdates(_ sender: Any?) { updaterController?.updater.checkForUpdates() }

    // MARK: - Global shortcuts and menu-bar mode

    private func registerGlobalHotKeys(suspended: Bool = false) {
        var bindings: [ShortcutAction: HotKeyShortcut] = [:]
        if !suspended {
            bindings[.newCapture] = ShortcutAction.newCapture.shortcut(in: defaults)
            if defaults.menuBarModeEnabled { bindings[.showEditor] = ShortcutAction.showEditor.shortcut(in: defaults) }
        }
        unavailableShortcuts = globalHotKeys.setBindings(bindings)
        preferencesWC?.unavailableShortcuts = unavailableShortcuts
    }

    private func setMenuBarMode(_ enabled: Bool) {
        guard setDockIcon(visible: !enabled || editorIsVisible) else {
            let alert = NSAlert()
            alert.messageText = L("Could not change menu-bar mode.")
            if let window = preferencesWC?.window { alert.beginSheetModal(for: window) }
            return
        }
        defaults.menuBarModeEnabled = enabled
        editor?.menuBarModeEnabled = enabled
        updateStatusItem()
        registerGlobalHotKeys()
        if !enabled && !editorIsVisible { showEditor(nil) }
        showPreferences(nil) // changing activation policy can order the Settings window out
    }

    private var editorIsVisible: Bool {
        guard let window = editor?.window else { return false }
        return !NSApp.isHidden && window.isVisible && !window.isMiniaturized
    }

    @discardableResult
    private func setDockIcon(visible: Bool) -> Bool {
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        if NSApp.activationPolicy() == policy || NSApp.setActivationPolicy(policy) { return true }
        NSLog("Kritz: could not %@ the Dock icon", visible ? "show" : "hide")
        return false
    }

    private func editorVisibilityChanged(_ visible: Bool) {
        if defaults.menuBarModeEnabled { setDockIcon(visible: visible) }
    }

    func applicationWillHide(_ notification: Notification) {
        // After ⌘H, opening Settings from the menu bar must not unhide the editor too.
        if defaults.menuBarModeEnabled { editor?.window?.orderOut(nil) }
    }

    func applicationDidHide(_ notification: Notification) {
        editorVisibilityChanged(false)
    }

    func applicationDidUnhide(_ notification: Notification) {
        editorVisibilityChanged(editorIsVisible)
    }

    private func updateStatusItem() {
        guard defaults.menuBarModeEnabled else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Kritz")
        item.button?.toolTip = "Kritz"
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, target: AnyObject) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = target
        }
        add(L("Show Editor"), #selector(showEditor(_:)), target: self)
        add(L("New Capture"), #selector(newScreenshot(_:)), target: self)
        add(L("Open Image…"), #selector(openImage(_:)), target: self)
        menu.addItem(.separator())
        add(L("Settings…"), #selector(showPreferences(_:)), target: self)
        add(L("Quit Kritz"), #selector(NSApplication.terminate(_:)), target: NSApp)
        item.menu = menu
        statusItem = item
    }

    @objc func showEditor(_ sender: Any?) {
        guard !isCapturing, let editor else { return }
        editor.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showPreferences(_ sender: Any?) {
        guard !isRequestingScreenAccess else { return }
        showPreferences(screenAccess: screenRecordingAccess)
    }

    private func showPreferences(screenAccess: ScreenRecordingAccess) {
        if preferencesWC == nil {
            let wc = PreferencesWindowController(defaults: defaults)
            wc.unavailableShortcuts = unavailableShortcuts
            wc.onUpdateHotKeys = { [weak self] in self?.registerGlobalHotKeys(suspended: $0) }
            wc.onModeChange = { [weak self] in self?.setMenuBarMode($0) }
            wc.onRequestScreenAccess = { [weak self] in self?.requestScreenRecordingFromSettings() }
            preferencesWC = wc
        }
        preferencesWC?.screenAccess = screenAccess
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate(ignoringOtherApps: true)
        preferencesWC?.showWindow(nil)
        preferencesWC?.window?.makeKeyAndOrderFront(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Returning from System Settings may make a grant effective. Don't request
        // permission, reopen a dismissed window, or start a capture on focus changes.
        if !isRequestingScreenAccess, let preferencesWC, preferencesWC.window?.isVisible == true {
            preferencesWC.screenAccess = screenRecordingAccess
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(checkForUpdates(_:)): return updaterController != nil
        case #selector(showEditor(_:)): return editor != nil && !isCapturing
        case #selector(repeatLastCapture(_:)): return canStartCapture && capture.canRepeat
        case #selector(newScreenshot(_:)), #selector(newScreenshotTimed(_:)),
             #selector(openImage(_:)): return canStartCapture
        default: return true
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A second process is asking to foreground this one, not to take a screenshot.
    func revealRunningInstance() {
        guard finishedLaunching else { revealAfterLaunch = true; return }
        guard !isRequestingScreenAccess else { return }
        if isCapturing || NSApp.modalWindow != nil {
            NSApp.activate(ignoringOtherApps: true)
        } else if editor != nil {
            showEditor(nil)
        } else {
            showPreferences(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminationDecision(reply: sender.reply(toApplicationShouldTerminate:))
    }

    func terminationDecision(reply: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        guard let editor else { return .terminateNow }
        if editor.window?.attachedSheet != nil {
            showEditor(nil)
            return .terminateCancel
        }
        guard editor.hasUnsavedChanges else { return .terminateNow }
        editor.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        editor.confirmClose(reply)
        return .terminateLater
    }

    /// Kritz keeps running with no window after the editor is closed (or a capture is
    /// cancelled). Re-opening it — Dock icon, Spotlight, or `open` — must then do
    /// something visible: restore the editor, or use the mode's idle entry point.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag || isCapturing || isRequestingScreenAccess { return true }
        if editor != nil {
            showEditor(nil)
        } else if defaults.menuBarModeEnabled {
            showPreferences(nil)
        } else {
            startCapture(after: 0)
        }
        return true
    }

    // MARK: - Capture

    @objc func newScreenshot(_ sender: Any?) {
        startCapture(after: 0)
    }

    /// Timed capture. The sender's `tag` carries the delay in seconds.
    @objc func newScreenshotTimed(_ sender: NSMenuItem) {
        startCapture(after: TimeInterval(sender.tag))
    }

    private func startCapture(after delay: TimeInterval) {
        performCapture { done in capture.capture(delay: delay, completion: done) }
    }

    @objc func repeatLastCapture(_ sender: Any?) {
        guard capture.canRepeat else { return }
        performCapture { [weak self] done in self?.capture.repeatLast(completion: done) }
    }

    private var canStartCapture: Bool {
        !isCapturing && !isRequestingScreenAccess && editor?.window?.attachedSheet == nil && NSApp.modalWindow == nil
    }

    /// Checks access without prompting, then keeps Kritz out of the shot.
    func performCapture(_ work: (@escaping (CaptureResult) -> Void) -> Void) {
        guard canStartCapture else { return }
        let access = screenRecordingAccess
        guard access == .granted else {
            showPreferences(screenAccess: access)
            return
        }
        isCapturing = true
        let wasVisible = editorIsVisible
        let settingsWindow = preferencesWC?.window
        let settingsVisible = settingsWindow?.isVisible == true
        if wasVisible || NSApp.isHidden { editor?.hideWindow() }
        if settingsVisible || NSApp.isHidden { settingsWindow?.orderOut(nil) }
        if NSApp.isHidden { NSApp.unhide(nil) }
        work { [weak self] result in
            self?.isCapturing = false
            if settingsVisible { settingsWindow?.orderFront(nil) }
            if wasVisible { self?.editor?.showWindow(nil) }
            self?.handleCaptured(result)
        }
    }

    private func handleCaptured(_ result: CaptureResult) {
        let image: NSImage
        switch result {
        case .cancelled:
            return
        case .failed(let reason):
            presentCaptureError(reason)
            return
        case .image(let captured):
            image = captured
        }
        present(image: image)
    }

    /// Shows `image` in the editor, reusing the one open window (prompting to save any
    /// unsaved work first) or creating it. Shared by screen captures and File ▸ Open.
    func present(image: NSImage, makeEditor: (NSImage) -> EditorWindowController = { EditorWindowController(image: $0) }) {
        if let editor {
            // Reuse the open window; it prompts to save unsaved work before replacing.
            editor.showWindow(nil)
            editor.loadCapture(image)
        } else {
            let editor = makeEditor(image)
            editor.menuBarModeEnabled = defaults.menuBarModeEnabled
            editor.onVisibilityChange = { [weak self] visible in self?.editorVisibilityChanged(visible) }
            editor.onClose = { [weak self] _ in self?.editor = nil }
            self.editor = editor
            editor.showWindow(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Open an existing image

    @objc func openImage(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.prompt = L("Open")
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate(ignoringOtherApps: true)
        let load: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            guard let image = NSImage(contentsOf: url), image.size.width >= 1, image.size.height >= 1 else {
                self.presentOpenError()
                return
            }
            self.present(image: image)
        }
        // Sheet it on the editor window when one is open; otherwise a free-standing panel.
        if let window = editor?.window, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: load)
        } else {
            load(panel.runModal())
        }
    }

    private func presentOpenError() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Could not open the image")
        alert.informativeText = L("The file could not be read as an image. Please choose a different file.")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Permission & errors

    private var screenRecordingAccess: ScreenRecordingAccess {
        if preflightScreenAccess() { return .granted }
        return defaults.hasRequestedScreenRecording ? .needsSystemSettings : .notRequested
    }

    private func requestScreenRecordingFromSettings() {
        guard !isRequestingScreenAccess else { return }
        let access = screenRecordingAccess
        guard access == .notRequested else {
            preferencesWC?.screenAccess = access
            return
        }
        // The system dialog can reenter AppKit or relaunch the app. Remember the
        // request before calling it, but never persist a grant in place of preflight.
        defaults.hasRequestedScreenRecording = true
        isRequestingScreenAccess = true
        defer { isRequestingScreenAccess = false }
        let granted = requestScreenAccess()
        preferencesWC?.screenAccess = granted ? .granted : screenRecordingAccess
    }

    private func presentCaptureError(_ reason: String?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Screenshot failed")
        alert.informativeText = reason ?? L("The screen capture could not be completed. Please try again.")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - About

    @objc func showAbout(_ sender: Any?) {
        let body = NSMutableParagraphStyle()
        body.alignment = .center
        body.lineSpacing = 2

        let credits = NSMutableAttributedString()
        func line(_ text: String, size: CGFloat = 11, color: NSColor = .labelColor) {
            credits.append(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size),
                .foregroundColor: color,
                .paragraphStyle: body
            ]))
        }

        line(L("A lightweight, native screenshot annotation app for macOS. An open-source replacement for the discontinued Skitch.") + "\n\n")
        line(L("No cloud, no login, no subscription.") + "\n\n", color: .secondaryLabelColor)
        line("MIT License · © 2026 Johannes Jacob\n", size: 10, color: .secondaryLabelColor)

        let link = "https://github.com/jojacobsen/Kritz"
        credits.append(NSAttributedString(string: link, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .link: URL(string: link)!,
            .paragraphStyle: body
        ]))

        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Menu

    private func setupMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        let about = NSMenuItem(title: L("About Kritz"), action: #selector(showAbout(_:)), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        let updates = NSMenuItem(title: L("Check for Updates…"),
                                 action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        updates.target = self
        appMenu.addItem(updates)
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: L("Settings…"),
                                  action: #selector(showPreferences(_:)), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Hide Kritz"),
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: L("Quit Kritz"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File menu
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: L("File"))
        fileItem.submenu = fileMenu

        let new = NSMenuItem(title: L("New Screenshot"),
                             action: #selector(newScreenshot(_:)), keyEquivalent: "n")
        new.target = self
        fileMenu.addItem(new)

        let open = NSMenuItem(title: L("Open Image…"),
                              action: #selector(openImage(_:)), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(open)

        let timerItem = NSMenuItem(title: L("Timed Capture"), action: nil, keyEquivalent: "")
        let timerMenu = NSMenu()
        for seconds in AppDelegate.timerPresets {
            let item = NSMenuItem(title: String(format: L("After %d seconds"), seconds),
                                  action: #selector(newScreenshotTimed(_:)), keyEquivalent: "")
            item.tag = seconds
            item.target = self
            timerMenu.addItem(item)
        }
        timerItem.submenu = timerMenu
        fileMenu.addItem(timerItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(title: L("Save…"),
                                    action: #selector(EditorWindowController.saveDocument(_:)),
                                    keyEquivalent: "s"))
        fileMenu.addItem(NSMenuItem(title: L("Print…"),
                                    action: #selector(EditorWindowController.printDocument(_:)),
                                    keyEquivalent: "p"))

        // Edit menu
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: L("Edit"))
        editItem.submenu = editMenu
        editMenu.addItem(NSMenuItem(title: L("Undo"),
                                    action: #selector(EditorWindowController.undo(_:)),
                                    keyEquivalent: "z"))
        let redo = NSMenuItem(title: L("Redo"),
                              action: #selector(EditorWindowController.redo(_:)), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        let copyImage = NSMenuItem(title: L("Copy Image"),
                                   action: #selector(EditorWindowController.copyImage(_:)),
                                   keyEquivalent: "c")
        copyImage.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(copyImage)
        editMenu.addItem(NSMenuItem(title: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))

        // Tools menu
        let toolsItem = NSMenuItem()
        mainMenu.addItem(toolsItem)
        let toolsMenu = NSMenu(title: L("Tools"))
        toolsItem.submenu = toolsMenu
        toolsMenu.addItem(NSMenuItem(title: L("Recognize Text (OCR)"),
                                     action: #selector(EditorWindowController.recognizeText(_:)), keyEquivalent: ""))
        toolsMenu.addItem(NSMenuItem(title: L("Read QR Code"),
                                     action: #selector(EditorWindowController.readQRCode(_:)), keyEquivalent: ""))
        toolsMenu.addItem(.separator())
        let repeatItem = NSMenuItem(title: L("Repeat Last Area"),
                                    action: #selector(repeatLastCapture(_:)), keyEquivalent: "r")
        repeatItem.keyEquivalentModifierMask = [.command, .shift]
        repeatItem.target = self
        toolsMenu.addItem(repeatItem)

        NSApp.mainMenu = mainMenu
    }
}
