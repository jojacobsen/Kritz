import AppKit
import ScreenCaptureKit

/// Outcome of a capture attempt. Distinguishes a user cancel (press Esc on the
/// selection overlay) from a genuine failure, so the app only shows an error in
/// the latter case.
enum CaptureResult {
    case image(NSImage)
    case cancelled
    case failed(String?)   // optional human-readable reason
}

/// Capture pipeline:
///   1. Show our own crosshair overlay → user drags a region.
///   2. If a delay is set, run a visible countdown (so the user can set up the scene,
///      e.g. open a menu). This is why the timer works the way you'd expect:
///      pick the box first, *then* the timer runs, *then* it captures.
///   3. Grab just that region of the display in-process with ScreenCaptureKit.
final class CaptureController {

    private var selection: SelectionOverlay?
    private var lastRect: CGRect?

    var canRepeat: Bool { lastRect != nil }

    /// `delay` in seconds; 0 = capture immediately after the region is chosen.
    /// The selection overlay itself runs the countdown (keeping the region bright), so by the
    /// time we get `rect` back the countdown has already finished. `rect` is in global screen
    /// coordinates, so the region can be picked on any connected display.
    func capture(delay: TimeInterval, completion: @escaping (CaptureResult) -> Void) {
        let overlay = SelectionOverlay()
        selection = overlay
        overlay.begin(delay: delay) { [weak self] rect in
            self?.selection = nil
            guard let rect else { completion(.cancelled); return } // cancelled
            self?.lastRect = rect
            self?.grab(globalRect: rect, completion: completion)
        }
    }

    /// Re-captures the most recently selected region without asking again.
    func repeatLast(completion: @escaping (CaptureResult) -> Void) {
        guard let rect = lastRect else { completion(.cancelled); return }
        grab(globalRect: rect, completion: completion)
    }

    /// The display the selection falls on the most (selections that straddle two monitors
    /// are captured from whichever one holds the larger part).
    private func screen(for globalRect: CGRect) -> NSScreen? {
        NSScreen.screens.max {
            $0.frame.intersection(globalRect).area < $1.frame.intersection(globalRect).area
        } ?? NSScreen.main
    }

    private func grab(globalRect: CGRect, completion: @escaping (CaptureResult) -> Void) {
        guard let screen = screen(for: globalRect),
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? CGDirectDisplayID
        else { completion(.failed(nil)); return }
        let scale = screen.backingScaleFactor
        // Region relative to the target screen, clamped to it, flipped to the top-left
        // origin ScreenCaptureKit's `sourceRect` uses (display points).
        let local = globalRect.intersection(screen.frame)
            .offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        guard local.width >= 1, local.height >= 1 else { completion(.failed(nil)); return }
        let sourceRect = CGRect(x: local.minX, y: screen.frame.height - local.maxY,
                                width: local.width, height: local.height)

        Task { @MainActor in
            do {
                let cg = try await Self.screenshot(displayID: displayID, sourceRect: sourceRect,
                                                   scale: scale)
                Self.playShutterSound()
                let size = NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
                completion(.image(NSImage(cgImage: cg, size: size)))
            } catch {
                NSLog("Kritz: screen capture failed: \(error)")
                completion(.failed(error.localizedDescription))
            }
        }
    }

    /// Grabs `sourceRect` of one display in-process via ScreenCaptureKit. Kritz's own windows
    /// (the fading selection overlay, the editor) are excluded from the shot, so no settle
    /// delay is needed. Unlike shelling out to `screencapture`, nothing is written to disk —
    /// `screencapture` queries Spotlight for the file it writes, which stalls the capture for
    /// ~50 s whenever `mds` is wedged.
    private static func screenshot(displayID: CGDirectDisplayID, sourceRect: CGRect,
                                   scale: CGFloat) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        let ownApps = content.applications.filter {
            $0.processID == ProcessInfo.processInfo.processIdentifier
        }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps,
                                     exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = Int((sourceRect.width * scale).rounded())
        config.height = Int((sourceRect.height * scale).rounded())
        config.scalesToFit = false
        config.showsCursor = false
        config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// The same shutter sound `screencapture` plays.
    private static let shutterSound = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        byReference: true)

    private static func playShutterSound() {
        shutterSound?.stop()
        shutterSound?.play()
    }

    private enum CaptureError: LocalizedError {
        case displayNotFound
        var errorDescription: String? { "Display not found" }
    }
}
