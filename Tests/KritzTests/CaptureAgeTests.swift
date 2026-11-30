import AppKit
import XCTest
@testable import Kritz

@MainActor
final class CaptureAgeTests: XCTestCase {
    private func image(_ width: CGFloat) -> NSImage {
        _ = NSApplication.shared
        return NSImage(size: NSSize(width: width, height: 80), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(rect: rect).fill()
            return true
        }
    }

    private func annotate(_ window: NSWindow) throws -> CanvasView {
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        canvas.currentTool = .counter
        let location = canvas.convert(NSPoint(x: 40, y: 40), to: nil)
        canvas.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)))
        XCTAssertEqual(canvas.annotations.count, 1)
        return canvas
    }

    private func answer(_ response: NSApplication.ModalResponse, in window: NSWindow,
                        until applied: @escaping () -> Bool) throws {
        let sheet = try XCTUnwrap(window.attachedSheet)
        window.endSheet(sheet, returnCode: response)
        let settled = expectation(for: NSPredicate { _, _ in window.attachedSheet !== sheet && applied() },
                                  evaluatedWith: nil)
        wait(for: [settled], timeout: 5)
    }

    func testReplacementUsesTheIntervalBetweenAcceptedCaptures() throws {
        let app = AppDelegate()
        func capture(_ result: CaptureResult) -> EditorWindowController? {
            app.loadCapture(result) { XCTFail("Unexpected capture error: \($0 ?? "unknown")") }
        }
        let start = ContinuousClock.now.advanced(by: .seconds(-600))
        let editor = try XCTUnwrap(capture(.image(image(80), capturedAt: start)))
        defer { editor.close() }
        let window = try XCTUnwrap(editor.window)
        let canvas = try annotate(window)

        for age in [Duration.seconds(60) - .nanoseconds(1), .seconds(60)] {
            XCTAssertTrue(capture(.image(image(96), capturedAt: start.advanced(by: age))) === editor)
            try answer(.alertSecondButtonReturn, in: window) { !editor.hasPendingDocumentDecision }
            XCTAssertEqual(canvas.pixelSize.width, 80)
            XCTAssertEqual(canvas.annotations.count, 1)
        }
        XCTAssertNil(capture(.cancelled))
        var failure: String?
        XCTAssertNil(app.loadCapture(.failed("Synthetic capture failure")) { failure = $0 })
        XCTAssertEqual(failure, "Synthetic capture failure")
        XCTAssertEqual(canvas.pixelSize.width, 80)
        XCTAssertEqual(canvas.annotations.count, 1)

        let justOver = start.advanced(by: .seconds(60) + .nanoseconds(1))
        XCTAssertTrue(capture(.image(image(112), capturedAt: justOver)) === editor)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(canvas.pixelSize.width, 112)
        XCTAssertTrue(canvas.annotations.isEmpty)

        editor.loadImage(image(128), capturedAt: justOver.advanced(by: .seconds(60)))
        try answer(.alertThirdButtonReturn, in: window) { canvas.pixelSize.width == 128 }
    }

    func testOpeningAFileAndDiscardingImportedEditsAlwaysPrompt() throws {
        let app = AppDelegate()
        let old = ContinuousClock.now.advanced(by: .seconds(-600))
        let editor = app.loadEditor(image: image(80), capturedAt: old)
        defer { editor.close() }
        let window = try XCTUnwrap(editor.window)

        XCTAssertTrue(app.loadEditor(image: image(96), capturedAt: nil) === editor)
        try answer(.alertThirdButtonReturn, in: window) { !editor.hasPendingDocumentDecision }
        let canvas = try annotate(window)
        editor.loadImage(image(112), capturedAt: .now)
        try answer(.alertSecondButtonReturn, in: window) { !editor.hasPendingDocumentDecision }
        XCTAssertEqual(canvas.pixelSize.width, 96)
        XCTAssertEqual(canvas.annotations.count, 1)

        var reply: Bool?
        XCTAssertEqual(editor.requestClose { reply = $0 }, .terminateLater)
        try answer(.alertSecondButtonReturn, in: window) { reply == false }
        XCTAssertFalse(editor.windowShouldClose(window))
        let closed = expectation(forNotification: NSWindow.willCloseNotification, object: window)
        try answer(.alertThirdButtonReturn, in: window) { !editor.hasPendingDocumentDecision }
        wait(for: [closed], timeout: 5)
        XCTAssertEqual(app.applicationShouldTerminate(NSApp), .terminateNow)
    }

    func testQuitAndCloseDoNotReconsiderAnUnansweredPrompt() throws {
        let app = AppDelegate()
        let start = ContinuousClock.now.advanced(by: .seconds(-600))
        let editor = app.loadEditor(image: image(80), capturedAt: start)
        defer { editor.close() }
        let window = try XCTUnwrap(editor.window)
        let canvas = try annotate(window)
        var reply: Bool?

        XCTAssertEqual(editor.requestClose(at: start.advanced(by: .seconds(60))) { reply = $0 }, .terminateLater)
        XCTAssertFalse(editor.windowShouldClose(window))
        XCTAssertEqual(app.applicationShouldTerminate(NSApp), .terminateCancel)
        XCTAssertNil(app.loadCapture(.image(image(96), capturedAt: .now)) { _ in XCTFail("Unexpected error") })
        XCTAssertNil(reply)
        try answer(.alertSecondButtonReturn, in: window) { reply == false }
        XCTAssertEqual(canvas.annotations.count, 1)
        XCTAssertEqual(canvas.pixelSize.width, 80)

        XCTAssertEqual(editor.requestClose(at: start.advanced(by: .seconds(60) + .nanoseconds(1))) { _ in
            XCTFail("No confirmation expected")
        }, .terminateNow)
        XCTAssertTrue(editor.windowShouldClose(window))
        XCTAssertEqual(app.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertNil(window.attachedSheet)
    }

    func testSaveBeforeReplacementKeepsTheOriginalUntilSaveSucceeds() throws {
        let start = ContinuousClock.now.advanced(by: .seconds(-600))
        var finishSave: ((URL?) -> Void)?
        let editor = EditorWindowController(image: image(80), capturedAt: start,
                                            chooseSaveURL: { _, reply in finishSave = reply })
        defer { editor.close() }
        let window = try XCTUnwrap(editor.window)
        let canvas = try annotate(window)
        editor.loadImage(image(96), capturedAt: start.advanced(by: .seconds(50)))
        try answer(.alertFirstButtonReturn, in: window) { finishSave != nil }
        editor.loadImage(image(128), capturedAt: .now)
        XCTAssertFalse(editor.windowShouldClose(window))
        XCTAssertEqual(editor.requestClose { _ in XCTFail("Save is pending") }, .terminateCancel)
        try XCTUnwrap(finishSave)(nil)
        XCTAssertEqual(canvas.pixelSize.width, 80)
        XCTAssertEqual(canvas.annotations.count, 1)

        editor.loadImage(image(112), capturedAt: start.advanced(by: .seconds(61)))
        XCTAssertEqual(canvas.pixelSize.width, 112)
        let accepted = start.advanced(by: .seconds(90))
        finishSave = nil
        editor.loadImage(image(128), capturedAt: accepted)
        try answer(.alertFirstButtonReturn, in: window) { finishSave != nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(finishSave)(url)
        let saved = try Data(contentsOf: url)
        XCTAssertEqual(NSBitmapImageRep(data: saved)?.pixelsWide, 112)
        XCTAssertEqual(canvas.pixelSize.width, 128)

        editor.loadImage(image(144), capturedAt: accepted.advanced(by: .seconds(60)))
        try answer(.alertSecondButtonReturn, in: window) { !editor.hasPendingDocumentDecision }
        editor.loadImage(image(160), capturedAt: accepted.advanced(by: .seconds(61)))
        XCTAssertEqual(canvas.pixelSize.width, 160)
        XCTAssertEqual(try Data(contentsOf: url), saved)
    }

    func testCleanRecentImageCanCloseQuitOrBeReplacedWithoutPrompting() throws {
        let app = AppDelegate()
        let start = ContinuousClock.now
        let editor = app.loadEditor(image: image(80), capturedAt: start)
        defer { editor.close() }
        let window = try XCTUnwrap(editor.window)
        let canvas = try XCTUnwrap(window.firstResponder as? CanvasView)
        canvas.isDirty = false // State after Copy or Save, without using the system clipboard.
        XCTAssertTrue(editor.windowShouldClose(window))
        XCTAssertEqual(app.applicationShouldTerminate(NSApp), .terminateNow)
        editor.loadImage(image(96), capturedAt: start)
        XCTAssertEqual(canvas.pixelSize.width, 96)
        XCTAssertNil(window.attachedSheet)
    }
}
