import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Kritz

@MainActor
final class MenuBarModeTests: XCTestCase {
    private func image() -> NSImage {
        _ = NSApplication.shared
        return NSImage(size: NSSize(width: 80, height: 80), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(rect: rect).fill()
            return true
        }
    }

    private func annotate(_ canvas: CanvasView, in window: NSWindow) throws {
        canvas.currentTool = .rect
        canvas.currentColor = .red
        func event(_ type: NSEvent.EventType, at point: CGFloat) throws -> NSEvent {
            let location = canvas.convert(NSPoint(x: point, y: point), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                                    timestamp: 0, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        canvas.mouseDown(with: try event(.leftMouseDown, at: 20))
        canvas.mouseUp(with: try event(.leftMouseUp, at: 60))
        XCTAssertEqual(canvas.annotations.count, 1)
    }

    private func assertHasRedStroke(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data), file: file, line: line)
        let color = try XCTUnwrap(bitmap.colorAt(x: 20, y: 40)?.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertGreaterThan(color.redComponent, 0.9, file: file, line: line)
        XCTAssertGreaterThan(color.redComponent - color.greenComponent, 0.6, file: file, line: line)
        XCTAssertGreaterThan(color.redComponent - color.blueComponent, 0.6, file: file, line: line)
    }

    func testCopyRestoreCancelSaveThenSaveAndRestoreSameAnnotations() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setString("previous content", forType: .string))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.menuBarModeEnabled = true
        let app = NSApplication.shared
        let oldPolicy = app.activationPolicy()
        XCTAssertTrue(app.setActivationPolicy(.accessory))
        defer { app.setActivationPolicy(oldPolicy) }
        let delegate = AppDelegate(defaults: defaults, preflightScreenAccess: { true })
        delegate.showPreferences(nil)
        let settings = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is PreferencesWindowController })
        defer { settings.close() }
        var finishPanel: ((URL?) -> Void)?
        delegate.present(image: image()) {
            EditorWindowController(image: $0, writePNG: board.replaceWithPNG, chooseSaveURL: { _, reply in finishPanel = reply })
        }
        let window = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is EditorWindowController })
        let editor = try XCTUnwrap(window.windowController as? EditorWindowController)
        defer { editor.close() }
        XCTAssertEqual(app.activationPolicy(), .regular)
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        try annotate(canvas, in: window)

        func press(_ character: String, _ key: Int, modifiers: NSEvent.ModifierFlags) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: character, charactersIgnoringModifiers: character,
                                                       isARepeat: false, keyCode: UInt16(key)))
            XCTAssertTrue(window.performKeyEquivalent(with: event))
        }

        XCTAssertTrue(settings.isVisible)
        try press("C", kVK_ANSI_C, modifiers: [.shift, .command])
        let items = try XCTUnwrap(board.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.types, [.png])
        let png = try XCTUnwrap(item.data(forType: .png))
        XCTAssertEqual(Array(png.prefix(8)), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        try assertHasRedStroke(png)
        XCTAssertNotNil(NSImage(pasteboard: board))
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(app.isHidden, "Copy should hide Kritz even with Settings open")
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertTrue(editor.hasUnsavedChanges)

        delegate.showEditor(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .regular)
        editor.undo(nil)
        XCTAssertTrue(canvas.annotations.isEmpty)
        editor.redo(nil)
        XCTAssertEqual(canvas.annotations.count, 1)

        delegate.showPreferences(nil)
        delegate.showEditor(nil)
        XCTAssertTrue(settings.isVisible)
        try press("s", kVK_ANSI_S, modifiers: .command)
        try XCTUnwrap(finishPanel)(nil) // Cancel
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(settings.isVisible)
        XCTAssertEqual(app.activationPolicy(), .regular)
        XCTAssertTrue(editor.hasUnsavedChanges)
        finishPanel = nil
        editor.saveDocument(nil)
        XCTAssertTrue(window.isVisible) // no hide just for opening the sheet
        try XCTUnwrap(finishPanel)(url)
        try assertHasRedStroke(Data(contentsOf: url))
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(app.isHidden, "Save should hide Kritz even with Settings open")
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertFalse(editor.hasUnsavedChanges)

        delegate.showEditor(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .regular)
        XCTAssertEqual(canvas.annotations.count, 1)
        editor.undo(nil)
        XCTAssertTrue(canvas.annotations.isEmpty)
        XCTAssertTrue(editor.hasUnsavedChanges)
    }

    func testLeavingMenuBarModeRestoresCopiedEditorAndCancelQuitPreservesEdits() throws {
        let app = NSApplication.shared
        let oldPolicy = app.activationPolicy()
        defer { app.setActivationPolicy(oldPolicy) }
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.menuBarModeEnabled = true
        for action in ShortcutAction.allCases { action.store(nil, in: defaults) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let delegate = AppDelegate(defaults: defaults, preflightScreenAccess: { true })
        delegate.present(image: image()) {
            EditorWindowController(image: $0, writePNG: board.replaceWithPNG, chooseSaveURL: { window, reply in
                window.beginSheet(NSPanel()) { _ in reply(nil) }
            })
        }
        let window = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is EditorWindowController })
        defer { window.close() }
        let editor = try XCTUnwrap(window.windowController as? EditorWindowController)
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        try annotate(canvas, in: window)
        editor.copyImage(nil)
        XCTAssertFalse(window.isVisible)

        delegate.showPreferences(nil)
        let settings = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is PreferencesWindowController })
        defer { settings.close() }
        let stack = try XCTUnwrap(settings.contentView as? NSStackView)
        let toggle = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSButton }.first)
        toggle.performClick(nil)
        XCTAssertFalse(defaults.menuBarModeEnabled)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(editor.hasUnsavedChanges)

        let cancelled = expectation(description: "Cancel declines termination")
        let decision = delegate.terminationDecision { terminate in
            XCTAssertFalse(terminate)
            cancelled.fulfill()
        }
        XCTAssertEqual(decision, .terminateLater)
        let confirmation = try XCTUnwrap(window.attachedSheet)
        window.endSheet(confirmation, returnCode: .alertSecondButtonReturn)
        wait(for: [cancelled], timeout: 3)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(editor.hasUnsavedChanges)
        XCTAssertEqual(canvas.annotations.count, 1)

        editor.saveDocument(nil)
        let saveSheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertEqual(delegate.applicationShouldTerminate(app), .terminateCancel)
        XCTAssertTrue(window.attachedSheet === saveSheet)
        window.endSheet(saveSheet, returnCode: .cancel)
    }

    func testFailedPNGExportLeavesExistingClipboardUntouched() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setString("keep this", forType: .string))
        let changeCount = board.changeCount
        let editor = EditorWindowController(image: NSImage(), writePNG: board.replaceWithPNG)
        defer { editor.close() }
        editor.menuBarModeEnabled = true
        editor.showWindow(nil)
        editor.copyImage(nil)

        XCTAssertEqual(board.changeCount, changeCount)
        XCTAssertEqual(board.string(forType: .string), "keep this")
        let window = try XCTUnwrap(editor.window)
        XCTAssertTrue(window.isVisible)
        let errorSheet = try XCTUnwrap(window.attachedSheet)
        window.endSheet(errorSheet)
    }

    func testFailedPasteboardAndFileWritesKeepTheDirtyEditorVisible() throws {
        let absentParent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for failCopy in [true, false] {
            let editor = EditorWindowController(image: image(), writePNG: { _ in false },
                                                chooseSaveURL: { _, reply in reply(absentParent.appendingPathComponent("shot.png")) })
            editor.menuBarModeEnabled = true
            let window = try XCTUnwrap(editor.window)
            editor.showWindow(nil)
            if failCopy { editor.copyImage(nil) } else { editor.saveDocument(nil) }
            XCTAssertTrue(window.isVisible)
            XCTAssertTrue(editor.hasUnsavedChanges)
            let errorSheet = try XCTUnwrap(window.attachedSheet)
            window.endSheet(errorSheet)
            editor.close()
        }
    }

    func testCanvasCopyAndMinimizeOrCloseRespectMode() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let editor = EditorWindowController(image: image(), writePNG: board.replaceWithPNG,
                                            chooseSaveURL: { _, reply in reply(nil) })
        defer { editor.close() }
        let window = try XCTUnwrap(editor.window)
        editor.showWindow(nil)
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        XCTAssertTrue(canvas.tryToPerform(#selector(NSText.copy(_:)), with: nil))
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(editor.hasUnsavedChanges) // existing Dock-mode behavior
        try annotate(canvas, in: window)

        editor.menuBarModeEnabled = true
        XCTAssertTrue(canvas.tryToPerform(#selector(NSText.copy(_:)), with: nil))
        XCTAssertFalse(window.isVisible)
        editor.showWindow(nil)
        window.performMiniaturize(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isMiniaturized)
        var closed = false
        editor.onClose = { _ in closed = true }
        editor.showWindow(nil)
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(closed)
        editor.showWindow(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(editor.hasUnsavedChanges)
        XCTAssertEqual(canvas.annotations.count, 1)
    }

    func testSettingsToggleCreatesStatusMenuAndShowEditorRestoresTheHiddenWindow() throws {
        let app = NSApplication.shared
        let oldPolicy = app.activationPolicy()
        defer { app.setActivationPolicy(oldPolicy) }
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for action in ShortcutAction.allCases { action.store(nil, in: defaults) } // don't claim the user's keys
        let delegate = AppDelegate(defaults: defaults, preflightScreenAccess: { true })
        delegate.showPreferences(nil)
        let settings = try XCTUnwrap(app.windows.first { $0.windowController is PreferencesWindowController })
        defer { settings.close() }
        let stack = try XCTUnwrap(settings.contentView as? NSStackView)
        let toggle = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSButton }.first)
        let grid = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSGridView }.first)
        let restoreRecorder = try XCTUnwrap(grid.cell(atColumnIndex: 1, rowIndex: 1).contentView as? NSButton)
        stack.layoutSubtreeIfNeeded()
        XCTAssertTrue(stack.bounds.contains(restoreRecorder.convert(restoreRecorder.bounds, to: stack)))
        XCTAssertFalse(restoreRecorder.isEnabled)
        XCTAssertNil(delegate.statusItem)

        toggle.performClick(nil)
        XCTAssertTrue(defaults.menuBarModeEnabled)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertTrue(restoreRecorder.isEnabled)
        XCTAssertNotNil(delegate.statusItem?.button?.image)
        let statusItem = try XCTUnwrap(delegate.statusItem)
        let menu = try XCTUnwrap(statusItem.menu)
        func item(_ selector: Selector) throws -> NSMenuItem {
            try XCTUnwrap(menu.items.first { $0.action == selector })
        }
        let show = try item(#selector(AppDelegate.showEditor(_:)))
        menu.update()
        XCTAssertFalse(show.isEnabled)
        XCTAssertTrue(try item(#selector(AppDelegate.newScreenshot(_:))).target === delegate)
        XCTAssertTrue(try item(#selector(NSApplication.terminate(_:))).target === app)

        delegate.performCapture { finish in
            XCTAssertEqual(app.activationPolicy(), .accessory)
            XCTAssertFalse(settings.isVisible)
            finish(.image(image()))
        }
        XCTAssertTrue(delegate.statusItem === statusItem)
        XCTAssertEqual(app.activationPolicy(), .regular)
        let window = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is EditorWindowController })
        defer { window.close() }
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        try annotate(canvas, in: window)
        delegate.performCapture { finish in
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(app.activationPolicy(), .accessory)
            finish(.cancelled)
        }
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .regular)
        window.performMiniaturize(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertTrue(settings.isVisible)
        delegate.showEditor(nil)
        XCTAssertEqual(app.activationPolicy(), .regular)
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertTrue(settings.isVisible)
        XCTAssertTrue(delegate.statusItem === statusItem)
        menu.update()
        XCTAssertTrue(show.isEnabled)
        menu.performActionForItem(at: menu.index(of: show))
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .regular)
        XCTAssertEqual(canvas.annotations.count, 1)

        delegate.applicationWillHide(Notification(name: NSApplication.willHideNotification))
        delegate.applicationDidHide(Notification(name: NSApplication.didHideNotification))
        settings.orderOut(nil)
        menu.performActionForItem(at: menu.index(of: try item(#selector(AppDelegate.showPreferences(_:)))))
        XCTAssertTrue(settings.isVisible)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        toggle.performClick(nil)
        XCTAssertFalse(defaults.menuBarModeEnabled)
        XCTAssertEqual(app.activationPolicy(), .regular)
        XCTAssertNil(delegate.statusItem)
        XCTAssertFalse(restoreRecorder.isEnabled)
    }

    func testDuplicateLaunchRevealsSettingsOrTheSameDirtyEditor() throws {
        let app = NSApplication.shared
        let oldPolicy = app.activationPolicy(), oldMenu = app.mainMenu
        defer { app.mainMenu = oldMenu; app.setActivationPolicy(oldPolicy) }
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.menuBarModeEnabled = true
        for action in ShortcutAction.allCases { action.store(nil, in: defaults) }
        var preflights = 0
        let delegate = AppDelegate(defaults: defaults, preflightScreenAccess: { preflights += 1; return false },
                                   requestScreenAccess: { XCTFail("A duplicate must not request screen access"); return false })
        delegate.revealRunningInstance() // handoff during startup
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer { if let item = delegate.statusItem { NSStatusBar.system.removeStatusItem(item) } }
        let settings = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is PreferencesWindowController })
        settings.close()
        XCTAssertEqual(preflights, 1) // Settings refreshed its status; no capture or permission request

        delegate.present(image: image())
        let window = try XCTUnwrap(app.windows.first { $0.isVisible && $0.windowController is EditorWindowController })
        defer { window.close() }
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        try annotate(canvas, in: window)
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        delegate.revealRunningInstance()
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(canvas.isDirty)
        XCTAssertEqual(canvas.annotations.count, 1)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(preflights, 1)
    }

    func testShortcutsKeepIndependentSettingsIncludingTheLegacyCaptureKey() throws {
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ShortcutAction.newCapture.shortcut(in: defaults)?.displayString, "⇧⌘2")
        XCTAssertEqual(ShortcutAction.showEditor.shortcut(in: defaults)?.displayString, "⇧⌘1")
        defaults.set(true, forKey: "GlobalCaptureHotKey.configured")
        defaults.set(-1, forKey: "GlobalCaptureHotKey.keyCode")
        let custom = HotKeyShortcut(keyCode: UInt16(kVK_ANSI_J), modifierFlags: [.option], keyLabel: "J")
        ShortcutAction.showEditor.store(custom, in: defaults)
        XCTAssertNil(ShortcutAction.newCapture.shortcut(in: defaults))
        XCTAssertEqual(ShortcutAction.showEditor.shortcut(in: defaults), custom)
        ShortcutAction.newCapture.store(custom, in: defaults)
        ShortcutAction.showEditor.store(nil, in: defaults)
        XCTAssertEqual(ShortcutAction.newCapture.shortcut(in: defaults), custom)
        XCTAssertNil(ShortcutAction.showEditor.shortcut(in: defaults))
    }

    func testCarbonDispatchesEachRegisteredActionAndIgnoresOthers() throws {
        _ = NSApplication.shared
        var fired: [ShortcutAction] = []
        let keys = GlobalHotKeys { fired.append($0) }
        let mods: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let capture = HotKeyShortcut(keyCode: UInt16(kVK_F17), modifierFlags: mods, keyLabel: "F17")
        let restore = HotKeyShortcut(keyCode: UInt16(kVK_F18), modifierFlags: mods, keyLabel: "F18")
        XCTAssertTrue(keys.setBindings([.newCapture: capture, .showEditor: restore]).isEmpty)

        // Send only to this test process, never synthesize system-wide key presses.
        func send(_ action: ShortcutAction, signature: OSType = GlobalHotKeys.signature) throws {
            var ref: EventRef?
            XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &ref), noErr)
            let event = try XCTUnwrap(ref)
            defer { ReleaseEvent(event) }
            var id = EventHotKeyID(signature: signature, id: action.rawValue)
            XCTAssertEqual(SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                             EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id), noErr)
            SendEventToEventTarget(event, GetEventDispatcherTarget())
        }
        try send(.newCapture)
        try send(.showEditor)
        try send(.newCapture, signature: 0)
        let sameBinding = HotKeyShortcut(keyCode: capture.keyCode, modifierFlags: mods, keyLabel: "different label")
        XCTAssertEqual(keys.setBindings([.newCapture: capture, .showEditor: sameBinding]), [.showEditor])
        try send(.showEditor)
        try send(.newCapture)
        XCTAssertEqual(fired, [.newCapture, .showEditor, .newCapture])
    }
}
