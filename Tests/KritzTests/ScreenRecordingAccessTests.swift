import AppKit
import XCTest
@testable import Kritz

@MainActor
final class ScreenRecordingAccessTests: XCTestCase {
    private func settings() throws -> PreferencesWindowController {
        try XCTUnwrap(NSApplication.shared.windows.filter(\.isVisible)
            .compactMap { $0.windowController as? PreferencesWindowController }.first)
    }

    func testDeniedLaunchReopensAndHotKeysNeverRepeatThePermissionRequest() throws {
        let app = NSApplication.shared
        let oldMenu = app.mainMenu
        defer { app.mainMenu = oldMenu }
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for action in ShortcutAction.allCases { action.store(nil, in: defaults) }

        var requests = 0
        var duringRequest: (() -> Void)?
        let delegate = AppDelegate(defaults: defaults, preflightScreenAccess: { false }, requestScreenAccess: {
            requests += 1
            duringRequest?()
            return false
        })
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let prefs = try settings()
        defer { prefs.close() }
        XCTAssertEqual(prefs.screenAccess, .notRequested)
        func retry() {
            delegate.newScreenshot(nil)
            delegate.repeatLastCapture(nil)
            _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
            delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        }
        retry()
        XCTAssertEqual(requests, 0)
        XCTAssertNil(app.modalWindow)
        XCTAssertTrue(try settings() === prefs)

        let content = try XCTUnwrap(prefs.window?.contentView as? NSStackView)
        let section = try XCTUnwrap(content.arrangedSubviews.compactMap { $0 as? NSStackView }.last)
        let button = try XCTUnwrap(section.arrangedSubviews.compactMap { $0 as? NSButton }.first)
        content.layoutSubtreeIfNeeded()
        XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)))
        XCTAssertEqual(button.title, L("Request Screen Recording…"))
        duringRequest = {
            XCTAssertTrue(defaults.hasRequestedScreenRecording)
            retry()
            prefs.onRequestScreenAccess?() // nested AppKit event while the native dialog is up
        }
        button.performClick(nil)
        duringRequest = nil
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(button.title, L("Open System Settings"))
        retry()
        XCTAssertEqual(prefs.screenAccess, .needsSystemSettings)
        XCTAssertNil(app.modalWindow)
        prefs.close()
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        XCTAssertFalse(prefs.window?.isVisible == true)

        let relaunched = AppDelegate(defaults: defaults, preflightScreenAccess: { false }, requestScreenAccess: {
            requests += 1
            return false
        })
        relaunched.newScreenshot(nil)
        let nextPrefs = try settings()
        defer { nextPrefs.close() }
        XCTAssertEqual(nextPrefs.screenAccess, .needsSystemSettings)
        nextPrefs.onRequestScreenAccess?()
        XCTAssertEqual(requests, 1)
    }

    func testImmediateGrantIsHonoredAndCaptureUsesCurrentPermission() throws {
        let suite = "KritzTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var granted = false, requests = 0, captures = 0
        let delegate = AppDelegate(defaults: defaults, preflightScreenAccess: { granted }, requestScreenAccess: {
            requests += 1
            return true
        })
        delegate.showPreferences(nil)
        let prefs = try settings()
        defer { prefs.close() }
        prefs.onRequestScreenAccess?()
        XCTAssertEqual(prefs.screenAccess, .granted) // don't tell a user who just granted access to grant it again
        granted = true
        delegate.performCapture { finish in captures += 1; finish(.cancelled) }
        granted = false
        delegate.performCapture { finish in captures += 1; finish(.cancelled) }
        XCTAssertEqual(captures, 1)
        XCTAssertEqual(prefs.screenAccess, .needsSystemSettings)
        granted = true // granted later in System Settings
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        XCTAssertEqual(prefs.screenAccess, .granted)
        XCTAssertEqual(requests, 1)
    }
}
