<div align="center">

<img src="docs/icon.png" width="160" alt="Kritz app icon" />

# Kritz

**A lightweight, native screenshot annotation app for macOS. An open-source replacement for the discontinued Skitch.**

No cloud. No login. No subscription. Capture → mark up → copy or save. Done.

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)](#requirements)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native%20arm64-black)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-AppKit-orange)](#building-from-source)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[**Download**](../../releases/latest) · [Features](#features) · [Build from source](#building-from-source) · [Roadmap](#roadmap)

<br>

<img src="docs/screenshot.png" width="820" alt="Kritz editor with the capture bar, tool palette and a screenshot open" />

</div>

---

## Why

[Skitch](https://en.wikipedia.org/wiki/Skitch) hasn't been meaningfully updated since 2020. It only runs under Rosetta on Apple Silicon and relied on an Evernote account. Kritz brings back the workflow a lot of people used every day (grab a region, slap an arrow or some text on it, copy it) as a small, fast, **fully native** app that keeps everything on your Mac.

## Features

- **Own crosshair capture overlay**: dims the screen, shows live dimensions, `Esc` cancels. Kritz moves itself out of the way so it never covers your shot.
- **Timed capture**: draw the region first, then a visible countdown runs (time to open a menu, hover a tooltip, and so on) with a tick sound, then it fires.
- **Annotate**: arrow, text, rectangle, ellipse, highlighter, and a freehand-friendly toolset.
- **Select tool**: click a placed element to **move and resize** it (arrows get start/end handles), `⌫` deletes.
- **Copy & paste**: `⇧⌘C` copies the annotated image as a lossless PNG (`⌘C` also works on the canvas); `⌘V` pastes an image from the clipboard as a movable element.
- **Optional menu-bar mode**: Kritz stays by the clock and appears in the Dock while you edit. Copy or save, return to your other app, then bring back the same editable capture with a global shortcut.
- **Step counter badges**, **ruler / measuring tool** (px), and **spotlight** to focus attention.
- **Color eyedropper**: pick any on-screen color as the draw color (HEX also goes to the clipboard).
- **OCR** (Apple Vision, offline) and **QR code reading** (CoreImage) straight from the screenshot.
- **Pixelate** sensitive information (CoreImage).
- **Crop** with a Skitch-style frame: 8 handles, rule-of-thirds grid, live dimensions, Apply/Cancel (`⏎` / `Esc`).
- **Draw past the edge** and the canvas grows with a white background instead of clipping.
- **Full undo/redo** for annotations *and* crop (`⌘Z` / `⇧⌘Z`).
- **Shutter sound** on capture, **repeat last area** (`⇧⌘R`), **PNG & JPEG export** (Save defaults to PNG).
- **Tidy UI**: a top bar (highlighted, centered capture + timer, undo/redo, copy/save) and a left tool palette, with the screenshot centered.
- **15 languages**: en, de, es, fr, it, pt-BR, nl, ru, zh-Hans/Hant, ja, ko, ar, hi, tr, pl. Kritz follows your system language.
- **Native Apple Silicon** (arm64), built in Swift/AppKit, not Electron.

## Requirements

- macOS 14 (Sonoma) or newer
- Apple Silicon (arm64)

## Install

1. Download `Kritz.dmg` from the [latest release](../../releases/latest).
2. Open the DMG and drag **Kritz** into **Applications**.
3. Launch Kritz. If screen capture isn't authorized, Kritz shows its nonmodal Settings window. Choose **Request Screen Recording…** there when you're ready. Launching, reopening, or retrying a capture doesn't trigger another permission request. **Open Image…** works without Screen Recording access.
4. If access is still off, use **Open System Settings** in Kritz and enable it under *Privacy & Security → Screen & System Audio Recording* (called *Screen Recording* on some versions of macOS):

   <img src="docs/screen-recording.png" width="420" alt="Enable the Screen Recording toggle for Kritz" />

5. If macOS asks, quit and reopen Kritz, then choose **New Capture**. Kritz checks the current permission before capturing; it doesn't take a screenshot just because you returned from System Settings.

The release DMG is **signed with a Developer ID and notarized by Apple**, so it opens without any Gatekeeper warning.

## Building from source

Kritz is a Swift Package Manager executable plus a small script that assembles the `.app` bundle.

```bash
git clone https://github.com/jojacobsen/Kritz.git
cd Kritz

# compile only (fast, for development)
swift build

# build the .app bundle (+ icon, localizations, ad-hoc signature)
./build-app.sh

# build and launch
./build-app.sh run
```

Open `Package.swift` directly in Xcode to build and debug the executable target there.

To test without replacing an installed release, build **Kritz Local** instead. It has separate preferences and its own Screen Recording entry:

```bash
./build-app.sh local
open build/Kritz.app
```

Ad-hoc signing means macOS may require a new grant after the executable changes. Grant access to the exact `build/Kritz.app` you're launching (use **+** in Screen Recording settings if necessary), then reopen that same bundle without rebuilding.

**One instance per macOS user:** Kritz and Kritz Local share a lock. Even `open -n` hands off to the running copy without registering another shortcut or taking a new capture. When idle, it shows the existing editor, or Settings if there is no editor. A quit or crash releases the lock automatically. Quit the running copy before switching builds. A new build also defers to a recognizable older Kritz already running, but older versions launched *afterwards* don't know about the lock.

### Menu-bar mode

Open **Kritz → Settings…** (`⌘,`) and select **Run Kritz in the menu bar**. The camera icon stays by the clock, even while you edit. Kritz starts without a Dock icon; taking a capture, opening an image, or choosing **Show Editor** adds the Dock icon while the editor is visible. Hiding the editor returns Kritz to the menu bar alone. Settings by itself doesn't add a Dock icon.

**Copy Image** and **Save** (`⌘S`) return you to your previous app after the clipboard or file write succeeds, even if Kritz Settings is open. Canceling the save sheet or encountering an error leaves the editor open. **Show Editor** brings back the same canvas, annotations, and undo history. Closing or minimizing the editor hides it without discarding it. A clipboard copy alone doesn't count as a saved file in this mode: Kritz asks before replacing unsaved work or quitting.

Kritz puts PNG image data on the clipboard, not a file. A receiving app can convert it to another format, including TIFF. Use **Save** when you need a `.png` file.

Both global shortcuts can be changed or cleared in Settings. **Settings…** and **Quit Kritz** are also in the camera menu. Turning the option off restores the Dock icon and shows any hidden editor with its unsaved edits intact.

### Manual release smoke test (macOS 26 and 27)

**This test captures your screen and replaces the system clipboard.** Run it only if that's OK, on a display with no private content. Save your work and quit any other copy of Kritz before opening the candidate so the single-instance lock doesn't redirect the test.

1. **Check permission separately on each OS.** The automated tests simulate Screen Recording responses. If access already works, record “already granted”; don't reset it to force a prompt. If testing a real denial, choose **Request Screen Recording…** in Kritz Settings, deny it, then retry capture: it should return to Settings without another system request. Grant access only when ready, and reopen the same candidate if macOS asks.
2. Enable **Run Kritz in the menu bar**. Note your configured **New Capture** and **Show Editor** shortcuts and leave Settings open. Open the [offline paste check](Tests/Fixtures/paste-smoke.html) from disk in a browser. Choose **Arm paste check**.
3. Use **New Capture** to select the page's A/B box, draw an arrow from A to B, and choose **Copy Image**. Immediately press `⌘V` **without clicking the browser or switching apps**. Expect Kritz and Settings to hide, the page to log focus loss and return, and the pasted preview to show your arrow. Record the browser-reported image type (the browser may convert PNG). A click back or `⌘Tab` invalidates the focus check, even if the image pastes.
4. Use **Show Editor** and check the same arrow is editable. Press `⌘S`, cancel, and confirm the editor stays visible with the arrow intact. Press `⌘S` again and save to a disposable `.png`. Kritz should hide, its camera icon should remain by the clock, and the saved image should contain the arrow.

### Shortcuts

| Action | Shortcut |
|---|---|
| New capture from any app | `⇧⌘2` (configurable) |
| Show the current editor from any app | `⇧⌘1` (configurable; menu-bar mode only) |
| New screenshot while editing | `⌘N` |
| Timed capture | *File → Timed Capture* |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Copy image | `⇧⌘C` or `⌘C` on the canvas |
| Save | `⌘S` |
| Settings | `⌘,` |
| Repeat last area | `⇧⌘R` |

## Project structure

```
Sources/Kritz/
  main.swift                   App entry point
  SingleInstance.swift         Per-user launch lock and handoff
  AppDelegate.swift            Menu, capture trigger, window management
  CaptureController.swift      Screen capture (screencapture + own crop)
  SelectionOverlay.swift       Crosshair region overlay + countdown
  CanvasView.swift             Drawing surface: annotations + export
  EditorWindowController.swift Editor window + toolbar
  Recognition.swift            OCR (Vision) + QR (CoreImage)
  Models.swift                 Annotation model, Tool enum
  Localization.swift           L("…") string helper
Localization/<lang>.lproj/     Translations (15 languages)
Assets/                        App icon (SVG source + compiled .icns)
build-app.sh                   Build the .app bundle + sign
```

## Localization

UI strings go through the `L(...)` helper. Translations live in `Localization/<lang>.lproj/Localizable.strings` and are copied into the bundle by `build-app.sh`. English is the key itself (no table entry needed).

**Add a language:** create `Localization/<code>.lproj/`, copy `Localizable.strings` from an existing language, translate, rebuild. Kritz follows the system language setting.

## Roadmap

- [x] Developer ID signing + Apple notarization (clean Gatekeeper install)
- [x] Multi-monitor selection (one overlay per screen)
- [x] Configurable global capture shortcut
- [x] Opt-in menu-bar mode with a separate Show Editor shortcut
- [ ] Drag-and-drop the result into other apps
- [ ] Pin to screen (always-on-top) · WCAG contrast checker
- [ ] Scrolling capture · nicer export backdrops
- [ ] Mac App Store build (sandbox + ScreenCaptureKit)

## Contributing

Issues and pull requests are welcome. For UI strings, please keep the English key and add/adjust the matching `.lproj` entries.

## License

[MIT](LICENSE) © 2026 Johannes Jacob
