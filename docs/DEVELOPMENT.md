# Developing Pluck

How to build, test and find your way around the code. For installing and using the app, see the [README](../README.md).

## Requirements & toolchain setup

- macOS 15+ on Apple Silicon.
- Blood `0.0.28` (looked up at `~/.blood/bin/blood`; `blood --version`).
- Clang 16+ and a matching modern macOS SDK. If your Command Line Tools are too old (for example Clang 14 / SDK 13.3), this setup works:
  - Homebrew `llvm@16` (`/opt/homebrew/opt/llvm@16/bin/clang`)
  - macOS 26.1 SDK extracted to `~/.local/macos-sdks/MacOSX26.1.sdk`
  - A wrapper at `~/.local/bin/blood-cc/clang` that replaces Blood's `-isysroot` with `--sysroot=<SDK>` so both compilation and linking use the new SDK.
- `Makefile` / `scripts/build_app.sh` automatically set `BLOOD_CC=~/.local/bin/blood-cc/clang` when present. On a machine with a new enough Clang + CLT SDK, no wrapper is needed.

## Build, run, test

```sh
make check          # blood check
make test           # blood test (57 tests: geometry, layout, config, annotations, history, renderer, PNG, JPEG bridge, flatten)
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
make screenshots      # refreshes the README images in docs/images from those frames
make smoke            # end-to-end menu/settings/hotkey/config smoke (PLUCK_SMOKE=1)
make overlay-smoke    # real AppKit overlay window + synthetic input smoke (PLUCK_OVERLAY_SMOKE=1)
make real-capture     # real ScreenCaptureKit capture + overlay + annotate + copy-to-clipboard (PLUCK_REAL_CAPTURE=1)
make capture-probe    # prints display info, permission status, and saves a real capture PNG
PLUCK_PERF_PROBE=1 ./build/Pluck           # per-frame cost of select/draw drags on the active display
PLUCK_CAPTURE_TRACE=1 make real-capture   # print capture stage timings
```

The smoke modes use the real NSWindow/Carbon/clipboard paths with synthetic events, and write inspection images to `/tmp/pluck_preview/` (including the real on-screen overlay and Settings window snapshots).

## Signing and notarization

Releases are ad-hoc signed and not notarized, which is why Gatekeeper blocks the first launch. To remove that prompt for users, sign with a Developer ID Application certificate and notarize (`xcrun notarytool submit ...`). This requires a paid Apple Developer account.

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

- **Launch at login** uses `SMAppService.mainApp`. macOS holds the on/off state and Settings reads it live. The first run from an Applications folder turns it on once and records `login_item_initialized` in `config.json`, so an opt-out sticks. Dev builds and copies run from the disk image never enable it on their own.
- **Blood drives the main loop** (`blood build` native): `pluck_pump` waits for AppKit/Carbon events, and all callbacks enqueue flat `PluckEvent`s that Blood drains. Queueing an event ends the wait, so an idle Pluck wakes about once a second without delaying hotkeys. No Objective-C callbacks re-enter Blood.
- **Logical points vs backing pixels**: all selection, annotation, layout and hit-test math is in logical points (top-left origin); scaling happens only when rendering/flattening to the Retina pixel buffer.
- **UI chrome vs exported image**: the on-screen framebuffer contains dim/border/handles/toolbars for the user; flattening re-crops the original screenshot and re-draws committed annotations (and active text/draft) onto a fresh buffer, so the exported image has no UI chrome and is pixel-identical to the annotation rendering.
- **Performance**: the main loop drains every queued input event and renders **at most one coalesced frame per batch**, so high-rate mouse/trackpad input never builds a backlog, no faster than the display refreshes. Each frame repaints only its damage: `draw_overlay` compares the session with what it painted last (selection cutout strips, border, toolbars, newest stroke segments) and redraws just those regions under a clip, which tests verify is byte-identical to a full repaint. Strokes are rasterized per row, so a long diagonal costs its length rather than its bounding box. The bridge presents through a small ring of IOSurfaces and copies only the changed regions, so Core Animation never re-uploads the whole screen. Measured at 3440×1440 on an M1 Max with `PLUCK_PERF_PROBE=1` (draw + present + commit): median 0.3–4.4 ms and p95 under 8 ms per frame for area selection and every drawing tool, against 19–70 ms before. ScreenCaptureKit shareable content is prefetched at launch (and refreshed after each capture); a tiny hidden 64×64 warm-up capture primes the screenshot pipeline, the overlay window is pre-created and reused, and the overlay window is a key-capable borderless `NSWindow` so real `NSEvent` key presses (Esc, Cmd/Ctrl+C, Undo, text) reach it. Warm capture-to-overlay time is ~67–75 ms (screenshot ~41–52 ms, sRGB BGRA conversion ~3–6 ms); the very first capture shortly after launch is ~120 ms. Set `PLUCK_CAPTURE_TRACE=1` to print the stage timings.
- **Copy** compresses its PNG at a fast deflate level and encodes the companion TIFF straight from the pixels, because the user waits on it. Saved files use the smaller level.

## Intro video

The README's intro film is generated from code in `promo/`: `film.js` draws every frame, `audio.py` synthesises the soundtrack. Both share one 120 BPM timeline, so change times in both. You need Google Chrome, Node 22+, ffmpeg, and Python 3 with numpy and scipy.

```sh
promo/build.sh                # full render to promo/pluck-intro.mp4, about 3 minutes
promo/build.sh --audio-only   # new soundtrack only (needs an earlier full render in promo/build)
# refresh the README's silent preview
ffmpeg -y -i promo/pluck-intro.mp4 -vf "fps=20,scale=960:-1:flags=lanczos" -c:v libwebp_anim -q:v 62 -compression_level 5 -loop 0 -an docs/images/intro.webp
```
