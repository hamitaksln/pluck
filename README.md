# Pluck

A fast, lightweight native macOS screenshot & annotation app inspired by Lightshot, written in [Blood](https://blood-lang.org/) with a thin Objective-C bridge for AppKit / Carbon / ScreenCaptureKit.

## Features

- **Menu Bar app** (`LSUIElement`, no Dock icon) with a template `camera.viewfinder` status icon.
  - Left-click the icon: start a Selected Area capture.
  - Right-click the icon: `Capture Selected Area (⇧F1)`, `Capture Full Area (⇧F2)`, `Settings… (⌘,)`, `Quit Pluck (⌘Q)`.
- **Customizable global hotkeys** via Carbon `RegisterEventHotKey` (no Accessibility permission needed).
  - Defaults: `Shift+F1` Selected Area, `Shift+F2` Full Area.
  - Settings window records a new combo on click; `Esc` cancels; duplicates are rejected with an inline warning; `Reset to Defaults` restores defaults.
  - Persisted to `~/Library/Application Support/Pluck/config.json`; changes re-register hotkeys immediately.
- **Retina screen capture** using ScreenCaptureKit (`SCScreenshotManager`) of the active display, with a Screen Recording permission check and guided prompt.
- **Fullscreen frozen overlay** above the menu bar on all Spaces, with a 45% dim cutout and `Select area` hint pill.
- **Selection engine**: click-drag to select, 8 resize handles (including inward handles for Full Area / ⌘A), drag to move (when no drawing tool is active), sharp cutout, dashed border, `W × H` dimension badge.
- **Floating toolbars** that auto-flip and clamp on every edge/corner: vertical annotation toolbar on the right of the selection, aligned to its bottom corner where the drag ends, horizontal Copy/Save/Close toolbar at bottom-right, hover states, disabled Undo, and tooltips.
- **Annotation tools**: Pen, Line, Arrow, Rectangle, Highlighter (translucent), Text (inline editor with caret), Color picker (9 curated colors), Undo/Redo.
  - Hold `Shift` for 15° angle snapping (Line/Arrow) and squares (Rectangle).
  - Scroll wheel / trackpad adjusts stroke width or font size with a brief `Npt` pill.
- **Export**:
  - `⌘C` / Copy: flattens the selection at full Retina resolution, PNG-encodes it in pure Blood, writes PNG + TIFF to the pasteboard, closes the overlay, and shows a `Copied to clipboard` HUD toast.
  - `⌘S` / Save: native `NSSavePanel` with timestamped default filename `Pluck_YYYY-MM-DD_HH-MM-SS.png`; supports PNG and JPEG (selected by extension).
- **Pure software renderer** in Blood: anti-aliased segments/triangles, rounded cards/shadows, dashed borders, rounded-rectangle SDF fills, highlighter masks, and an embedded anti-aliased system-font atlas (printable ASCII + `×`).

## Install from a release

1. Download `Pluck-0.1.4.dmg` from the GitHub **Releases** page.
2. Open the DMG and **drag Pluck into Applications**. (A `Read Me First.txt` with the same launch steps is included in the DMG.)
3. Launch **Pluck** from Applications.
   - The build is ad-hoc signed with a stable identifier requirement and is **not notarized with a paid Apple Developer ID**, so Gatekeeper blocks the first launch with **“Pluck” Not Opened — Apple could not verify “Pluck” is free of malware…**. The old right-click → Open shortcut no longer exists on macOS 15+.
   - Click **Done**, then open **System Settings → Privacy & Security**, scroll to **Security**, click **Open Anyway** next to Pluck, authenticate, and click **Open Anyway** again. You only need to do this once per installed copy.
   - Or from Terminal:
     ```sh
     xattr -dr com.apple.quarantine /Applications/Pluck.app
     open /Applications/Pluck.app
     ```
4. Allow Screen Recording in **System Settings → Privacy & Security → Screen & System Audio Recording**. If Pluck is already switched on from an older build, turn its switch **off and on once**, then relaunch.
5. The app lives in the Menu Bar (no Dock icon). Press `Shift+F1` for Selected Area, `Shift+F2` for Full Area, or click the Menu Bar icon.

> To eliminate the Gatekeeper prompt for other users, sign with a Developer ID Application certificate and notarize (`xcrun notarytool submit ...`) — this requires a paid Apple Developer account.

## Requirements & toolchain setup

- macOS 15+ on Apple Silicon.
- Blood `0.0.28` (installed here at `~/.blood/bin/blood`; `blood --version`).
- Clang 16+ and a matching modern macOS SDK. This host's Command Line Tools were too old (Clang 14 / SDK 13.3), so the working setup is:
  - Homebrew `llvm@16` (`/opt/homebrew/opt/llvm@16/bin/clang`)
  - macOS 26.1 SDK extracted to `~/.local/macos-sdks/MacOSX26.1.sdk`
  - A wrapper at `~/.local/bin/blood-cc/clang` that replaces Blood's `-isysroot` with `--sysroot=<SDK>` so both compilation and linking use the new SDK.
- `Makefile` / `scripts/build_app.sh` automatically set `BLOOD_CC=~/.local/bin/blood-cc/clang` when present. On a machine with a new enough Clang + CLT SDK, no wrapper is needed.

## Build, run, test

```sh
make check          # blood check
make test           # blood test (53 tests: geometry, layout, config, annotations, history, renderer, PNG, JPEG bridge, flatten)
make app            # builds build/Pluck.app (binary + Info.plist + stable-identity ad-hoc signature)
make dmg            # builds dist/Pluck-<version>.dmg (drag-to-Applications installer with Read Me First.txt)
open build/Pluck.app
# or run the raw binary for logs:
./scripts/build_app.sh && ./build/Pluck.app/Contents/MacOS/Pluck
```

First launch (or first capture) asks for **System Settings → Privacy & Security → Screen & System Audio Recording** permission for Pluck. Grant it and try a hotkey or the Menu Bar icon.

The app is signed ad-hoc with a **stable identifier-based designated requirement** (`designated => identifier "com.pluck.app"`), so the Screen Recording grant persists across rebuilds. If you granted permission to an earlier ad-hoc build (which binds the grant to a binary hash that changes on rebuild), toggle Pluck's switch in System Settings **off and on once** after installing this build; subsequent rebuilds keep working.

### Dev / verification targets

```sh
make preview          # renders synthetic UI frames to /tmp/pluck_preview/*.png
make smoke            # end-to-end menu/settings/hotkey/config smoke (PLUCK_SMOKE=1)
make overlay-smoke    # real AppKit overlay window + synthetic input smoke (PLUCK_OVERLAY_SMOKE=1)
make real-capture     # real ScreenCaptureKit capture + overlay + annotate + copy-to-clipboard (PLUCK_REAL_CAPTURE=1)
make capture-probe    # prints display info, permission status, and saves a real capture PNG
PLUCK_PERF_PROBE=1 ./build/Pluck           # per-frame cost of select/draw drags on the active display
PLUCK_CAPTURE_TRACE=1 make real-capture   # print capture stage timings
```

The smoke modes use the real NSWindow/Carbon/clipboard paths with synthetic events, and write inspection images to `/tmp/pluck_preview/` (including the real on-screen overlay and Settings window snapshots).

## Using Pluck

| Action | How |
|---|---|
| Capture Selected Area | `Shift+F1`, Menu Bar left-click, or status menu |
| Capture Full Area | `Shift+F2` or status menu |
| Select area | Click-drag on the dimmed overlay |
| Move selection | Drag inside it while no annotation tool is active (click an active tool again to return to move mode) |
| Resize selection | Drag any of the 8 white handles |
| Select full screen | `⌘A` (or `⌃A`; handles stay available inward) |
| Tools | Toolbar buttons or `P` Pen, `L` Line, `A` Arrow, `R` Rectangle, `H` Highlighter, `T` Text |
| Snap line/arrow / square rect | Hold `Shift` while dragging |
| Stroke width / font size | Scroll wheel or two-finger scroll while a tool is active |
| Change color | Color swatch button → choose from the 9-swatch palette |
| Text | Click inside selection with Text tool, type, `Return` or click outside to commit, `Esc` cancels editing |
| Undo / Redo | `⌘Z` / `⌘⇧Z` (or `⌃Z` / `⌃⇧Z`) or Undo toolbar button |
| Copy | `⌘C` (or `⌃C`) or Copy toolbar button |
| Save | `⌘S` (or `⌃S`) or Save toolbar button |
| Cancel capture | `Esc` or Close toolbar button |
| Settings | Status menu `Settings…`, or `⌘,` while Settings is focused |

## Architecture

```text
pluck/
├── package.blood                 # root package "pluck" (entry pluck.main)
├── workspace.blood               # members: [".", "packages/*"]
├── Info.plist                    # LSUIElement, com.pluck.app, macOS metadata, AppIcon
├── Makefile / scripts/build_app.sh
├── assets/
│   ├── AppIcon.icns              # generated app icon bundled into Pluck.app
│   └── AppIcon.png               # 1024px preview of the icon
├── src/
│   ├── main.blood                # boots config, bridge, event loop, env-gated test modes
│   ├── app/
│   │   ├── config.blood          # hotkey model, validation, JSON, persistence (tests in config_tests.blood)
│   │   ├── actions.blood         # bridge event → Action mapping
│   │   ├── state.blood           # AppState machine, settings + config side effects
│   │   ├── session.blood         # CaptureSession state & pure interaction logic
│   │   ├── overlay.blood         # capture start/close, overlay event dispatch, present, hint timer
│   │   ├── overlay_draw.blood    # overlay UI chrome & vector icons renderer
│   │   ├── export.blood          # flattening, clipboard copy, save panel + PNG/JPEG
│   │   ├── layout.blood          # toolbar/palette/badge/tooltip auto-positioning (tests)
│   │   ├── preview.blood         # developer synthetic preview frames
│   │   ├── smoke.blood           # Phase 1 smoke harness
│   │   └── overlay_smoke.blood   # overlay/real-capture smoke harness + probe
│   ├── core/
│   │   ├── geometry.blood        # Rect/Point, drag, move, 8-handle resize, Retina pixels
│   │   ├── annotation.blood      # tools, colors, shapes, Shift snap math
│   │   ├── history.blood         # undo/redo stacks
│   │   ├── font.blood            # embedded font atlas loader/measurement
│   │   ├── font_data.blood       # generated by tools/gen_font.m (not hand-edited)
│   │   └── render.blood          # pure RGBA rasterizer (AA lines, rounded shapes, text, dim)
│   └── image/
│       └── encode.blood          # pure Blood PNG encoder (zlib via std.compress.deflate)
├── packages/macos_ffi/           # the only place with FFI / Objective-C
│   ├── native/macos_bridge.m     # AppKit/Carbon/ScreenCaptureKit/ImageIO bridge + event queue
│   └── src/macos_ffi.blood       # typed Blood bindings & wrappers
├── tools/
│   ├── gen_icon.swift            # regenerates assets/AppIcon.icns (`make icon`)
│   └── gen_font.m                # regenerates src/core/font_data.blood
```

### Design notes

- **Blood drives the main loop** (`blood build` native): `pluck_pump` waits briefly for AppKit/Carbon events, and all callbacks enqueue flat `PluckEvent`s that Blood drains. No Objective-C callbacks re-enter Blood.
- **Logical points vs backing pixels**: all selection, annotation, layout and hit-test math is in logical points (top-left origin); scaling happens only when rendering/flattening to the Retina pixel buffer.
- **UI chrome vs exported image**: the on-screen framebuffer contains dim/border/handles/toolbars for the user; flattening re-crops the original screenshot and re-draws committed annotations (and active text/draft) onto a fresh buffer, so the exported image has no UI chrome and is pixel-identical to the annotation rendering.
- **Performance**: the main loop drains every queued input event and renders **at most one coalesced frame per batch**, so high-rate mouse/trackpad input never builds a backlog, no faster than the display refreshes. Each frame repaints only its damage: `draw_overlay` compares the session with what it painted last (selection cutout strips, border, toolbars, newest stroke segments) and redraws just those regions under a clip, which tests verify is byte-identical to a full repaint. Strokes are rasterized per row, so a long diagonal costs its length rather than its bounding box. The bridge presents through a small ring of IOSurfaces and copies only the changed regions, so Core Animation never re-uploads the whole screen. Measured at 3440×1440 on an M1 Max with `PLUCK_PERF_PROBE=1` (draw + present + commit): median 0.3–4.4 ms and p95 under 8 ms per frame for area selection and every drawing tool, against 19–70 ms before. ScreenCaptureKit shareable content is prefetched at launch (and refreshed after each capture); a tiny hidden 64×64 warm-up capture primes the screenshot pipeline, the overlay window is pre-created and reused, and the overlay window is a key-capable borderless `NSWindow` so real `NSEvent` key presses (Esc, Cmd/Ctrl+C, Undo, text) reach it. Warm capture-to-overlay time is ~67–75 ms (screenshot ~41–52 ms, sRGB BGRA conversion ~3–6 ms); the very first capture shortly after launch is ~120 ms. Set `PLUCK_CAPTURE_TRACE=1` to print the stage timings.

## Known limitations

- Capture targets the **active display** (the screen containing the mouse pointer), not a stitched multi-display image. The overlay joins all Spaces and works on any connected display.
- The embedded bitmap font covers printable ASCII plus `×`; other Unicode characters in text annotations render as `?` (native AppKit Settings/menu text handles full Unicode).
- Color picker palette has 9 curated colors; there is no arbitrary color picker.
- JPEG encoding uses ImageIO in the bridge; PNG is pure Blood.
- Redo is available by shortcut (`⌘⇧Z`); there is no Redo toolbar button.
