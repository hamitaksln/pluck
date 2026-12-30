# Project Plan: Pluck (Lightshot-Inspired macOS Screenshot App in Blood)

## 1. Agent Onboarding & Toolchain Setup (Read First)

Before writing any application code, the agent **must** set up and learn the Blood language toolchain:

1. **Install Blood & Read Official Agent Docs:**
   * Repository: `https://github.com/anomalyco/blood`
   * Website: `https://blood-lang.org/`
   * Read `skills/blood/SKILL.md` from the Blood repository and use the built-in `blood guide` CLI command for language syntax, `needs`/`provide` effects, FFI, and testing conventions.

2. **Verify macOS Environment:**
   * Confirm Xcode Command Line Tools (`clang`, macOS SDK) are installed on the host Mac (Apple Silicon `arm64` or Intel `x86_64`).
   * Verify `blood check`, `blood test`, and `blood run` work cleanly.
   * Verify local FFI compilation and linking against macOS system frameworks (`Cocoa`, `AppKit`, `CoreGraphics`, `ScreenCaptureKit`, `Carbon`, `UniformTypeIdentifiers`) via a thin C/Objective-C bridge shim where needed.

3. **Development Loop:**
   * Use `blood check` for sub-second incremental type checking after every edit.
   * Use `blood test` to run unit and property-based tests on the pure core logic before testing the live macOS GUI.

## 2. Product Vision & Core Goals

Build **Pluck**, a fast, lightweight, native macOS screenshot and annotation app inspired by **Lightshot** (`https://app.prntscr.com/`).

### Guiding Principles

* **Instant & Frictionless:** Triggering capture via the global hotkey or Menu Bar icon freezes the screen immediately (< 50ms perceived latency) with zero splash screens or clutter.
* **Simple, Clear UI/UX:** Every tool is immediately recognizable, toolbars never block the selected area, and standard macOS shortcuts (`Cmd+C`, `Cmd+S`, `Cmd+Z`, `Esc`) work effortlessly.
* **Customizable Hotkeys:** Users can easily configure global hotkeys for both **Selected Area** (default: `Shift + F1`) and **Full Area** (default: `Shift + F2`) directly from a compact Settings window.
* **Native macOS Feel:** Crisp Retina (`2x` / HiDPI) rendering, multi-monitor & Spaces support, native `NSSavePanel`, and a clean Menu Bar status icon that adapts to Light and Dark Mode.
* **Memory-Safe & Testable:** Keep all macOS `std.Unsafe` FFI and Objective-C bridging isolated in a thin platform layer; keep all selection geometry, annotation tools, undo/redo, config parsing, and UI layout in pure, testable Blood code.

## 3. UI/UX Specification

### 3.1 Idle State (macOS Menu Bar)

* App runs quietly as a Menu Bar app (`LSUIElement = YES` — no Dock icon) with a clean monochrome template icon (`NSStatusItem`) that automatically adapts to macOS Light/Dark Mode.
* **Left-click Menu Bar icon** or **press Global Hotkey**: Immediately triggers capture mode.
* **Default Global Hotkeys (User-Configurable):**
  * **Selected Area Capture:** `Shift + F1` (opens dimmed overlay ready to drag a selection).
  * **Full Area Capture:** `Shift + F2` (opens annotation overlay with the entire screen pre-selected).
* **Right-click Menu Bar icon** (or menu dropdown):
  * `Capture Selected Area (⇧F1)` *(dynamically reflects user's configured shortcut)*
  * `Capture Full Area (⇧F2)` *(dynamically reflects user's configured shortcut)*
  * `Settings… (⌘,)`
  * `Quit Pluck (⌘Q)`
* **Screen Recording Permission:** On first launch, gracefully check `CGPreflightScreenCaptureAccess()` and guide the user to **System Settings → Privacy & Security → Screen & System Audio Recording** if permission hasn't been granted yet.

### 3.2 Settings Window (Hotkey Configuration)

A clean, minimal native macOS window accessible via `Settings…` in the Menu Bar:

* **Two Shortcut Recorder Rows:**
  1. **Selected Area:** `[ ⇧ F1 ]` — Click to record a new key combination; press any key combo to bind, or `Esc` to cancel recording.
  2. **Full Area:** `[ ⇧ F2 ]` — Click to record a new key combination; press any key combo to bind, or `Esc` to cancel recording.
* **Reset to Defaults** button (restores `Shift + F1` and `Shift + F2`).
* **Validation & Feedback:**
  * Prevent binding the same shortcut to both actions (show inline warning).
  * Re-register Carbon global hotkeys immediately when changed (no app restart required).
  * Persist settings locally to `~/Library/Application Support/Pluck/config.json`.

### 3.3 Capture Overlay (Fullscreen)

* Captures the active display (or all connected displays) at full native Retina resolution into a frozen RGBA bitmap and displays it in a borderless, fullscreen `NSWindow` positioned above the Menu Bar and Dock (`NSScreenSaverWindowLevel` / `CGShieldingWindowLevel`, with `canJoinAllSpaces` and `fullScreenAuxiliary`).
* **Selected Area Mode (`Shift + F1`):** Entire screen is darkened with a semi-transparent dark overlay (`rgba(0, 0, 0, 0.45)`), crisp crosshair cursor (`NSCursor.crosshairCursor`), and a subtle hint pill (`"Select area"`) before the first drag.
* **Full Area Mode (`Shift + F2`):** Opens immediately with the selection set to the full display bounds and the floating annotation & action toolbars visible (docked cleanly inside the bottom-right / right edges so they stay on-screen).

### 3.4 Area Selection

* **Click & Drag:** Draws a clear, un-dimmed rectangular cutout revealing the original crisp Retina screenshot underneath.
* **Selection Border:** Clean 1pt dashed border (alternating white/dark dashes so it is visible on both light and dark backgrounds).
* **8 Resize Handles:** Crisp white squares with subtle dark borders at the 4 corners and 4 edge midpoints. Hovering updates the cursor appropriately.
* **Move Selection:** Dragging inside the selection (when no drawing tool is active) moves the selection box smoothly.
* **Dimension Badge:** Floating pill anchored at the top-left outside corner of the selection (e.g., `550 × 290`) in dark frosted style (`rgba(24, 24, 27, 0.85)`, white tabular-nums text, rounded corners). Automatically shifts inside if the selection touches the top edge of the screen.

### 3.5 Floating Toolbars (Auto-Positioning)

Toolbars appear immediately after the user releases the mouse button (or right away in Full Area mode). They **automatically flip/clamp** so they never go off-screen.

#### A. Vertical Annotation Toolbar (Anchored to the right edge of selection)

Clean rounded pill/card (`#FFFFFF` light surface with soft macOS-style drop shadow and subtle border, 32×32pt icon buttons with hover highlights and active accent state):

1. **Pen (Freehand)** — Smooth polyline drawing.
2. **Line** — Straight line (hold `Shift` to snap to 15°/45° angles).
3. **Arrow** — Straight line with a crisp, proportional arrowhead.
4. **Rectangle** — Outlined rectangle (hold `Shift` for square).
5. **Highlighter / Marker** — Thick, semi-transparent (`alpha ~0.4`) freehand stroke.
6. **Text** — Click anywhere in the selection to place an inline text box; type directly, press `Return` or click outside to commit.
7. **Color Picker** — Shows current color swatch; clicking opens a compact popover with 8–10 curated high-contrast colors (Red, Orange, Yellow, Green, Blue, Purple, Black, White).
8. **Undo (`Cmd+Z`)** — Reverts the last annotation. (Also support `Cmd+Shift+Z` for Redo).

*UX Polish:*
* **Scroll Wheel / Trackpad two-finger scroll** while a drawing tool is active adjusts stroke width (or font size for Text) with a brief, subtle indicator pill (e.g., `4pt`).
* **Tooltips** on hover showing tool name and shortcut (e.g., `Arrow (A)`, `Copy (⌘C)`).

#### B. Horizontal Action Toolbar (Anchored to the bottom-right edge of selection)

1. **Copy to Clipboard (`Cmd+C`)** — Flattens selection + annotations at full Retina resolution, copies PNG/TIFF image to `NSPasteboard`, closes overlay, and shows a brief non-intrusive HUD toast (`"Copied to clipboard"`).
2. **Save to File (`Cmd+S`)** — Opens native macOS `NSSavePanel` (defaulting to PNG, supporting JPEG) with a timestamped default filename (`Pluck_YYYY-MM-DD_HH-MM-SS.png`), saves flattened image, and closes overlay.
3. **Close / Cancel (`Esc`)** — Discards capture and returns to idle Menu Bar state.

## 4. Architecture & Blood Project Structure

Leverage Blood's **typed effects (`needs` / `provide`)**, **refinement types**, and **isolated FFI** to keep the codebase clean and verifiable.

```text
pluck/
├── blood.toml                  # Workspace / package manifest
├── plan.md                     # This plan
├── Info.plist                  # macOS bundle metadata (CFBundleIdentifier=com.pluck.app, LSUIElement=true, NSHighResolutionCapable=true)
├── src/
│   ├── main.blood              # Entry point: loads config & wires macOS services via `provide`
│   ├── app/
│   │   ├── state.blood         # AppState machine (Idle, Selecting, Editing, Saving, Settings)
│   │   ├── config.blood        # Hotkey config model, validation, serialization & defaults (Shift+F1 / Shift+F2)
│   │   ├── actions.blood       # Input events (Mouse, Trackpad, Keyboard, Tool clicks, Hotkey updates)
│   │   └── layout.blood        # Pure toolbar & badge auto-positioning math (in logical points)
│   ├── core/
│   │   ├── geometry.blood      # Rect, Point, Handle hit-testing, clamping, Retina scale math
│   │   ├── annotation.blood    # Vector shapes (Pen, Line, Arrow, Rect, Marker, Text)
│   │   ├── history.blood       # Undo / Redo command stack
│   │   └── render.blood        # Pure RGBA framebuffer rasterizer (shapes, AA lines, text)
│   ├── image/
│   │   └── encode.blood        # PNG / JPEG encoding for Save & Clipboard
│   └── services/
│       └── platform.blood      # Effect traits: ScreenCapture, Windowing, Clipboard, Hotkey, Dialog, ConfigStore
└── packages/
    └── macos_ffi/              # Local FFI package (ONLY place `std.Unsafe` is used)
        ├── blood.toml          # Declares `ffi` capability & links macOS frameworks
        ├── native/
        │   └── macos_bridge.m  # Thin Objective-C/C shim exposing clean C functions to Blood
        └── src/
            ├── bindings.blood  # Raw extern C declarations to macos_bridge.m
            ├── capture.blood   # ScreenCaptureKit / CGDisplayCreateImage Retina capture
            ├── window.blood    # Fullscreen overlay NSWindow + Settings NSWindow + NSStatusItem
            ├── hotkey.blood    # Carbon RegisterEventHotKey dynamic registration/unregistration
            ├── clipboard.blood # NSPasteboard PNG image copy
            └── dialog.blood    # NSSavePanel native save dialog
```

### Why a Thin Objective-C Bridge (`macos_bridge.m`) + Pure Software Rasterizer?

* **Clean FFI:** macOS UI APIs (`AppKit`, `ScreenCaptureKit`) are Objective-C/Swift-first. A small, well-contained `macos_bridge.m` exposing flat C functions makes Blood's C FFI rock-solid, readable, and easy to maintain.
* **Pixel-Identical Output:** Rendering annotations directly onto an RGBA pixel buffer in `core/render.blood` and presenting it via `CGImage` / `CALayer` guarantees that what the user sees on the overlay is 100% identical to what is copied to `NSPasteboard` or saved to PNG.
* **Deterministic Testing:** All geometry, Retina coordinate conversion, toolbar clamping, hotkey config validation, undo/redo, and rasterization remain 100% pure and testable via `blood test`.

## 5. Phased Implementation Roadmap

### Phase 1: Project Skeleton, macOS Bridge, Menu Bar & Customizable Hotkeys

* [ ] Initialize Blood project (`blood new pluck`) and create local `packages/macos_ffi` package with `macos_bridge.m`.
* [ ] Implement `NSApplication` lifecycle as an accessory/Menu Bar app (`NSApplicationActivationPolicyAccessory`) with an `NSStatusItem` icon and menu (`Capture Selected Area`, `Capture Full Area`, `Settings…`, `Quit Pluck`).
* [ ] Implement `app/config.blood` with defaults (**Selected Area:** `Shift + F1`, **Full Area:** `Shift + F2`), validation (no duplicate bindings), and JSON persistence in `~/Library/Application Support/Pluck/config.json`.
* [ ] Register/unregister both global hotkeys dynamically using Carbon `RegisterEventHotKey` (no Accessibility permission required).
* [ ] Build the compact native **Settings** window with shortcut recorder controls for Selected Area and Full Area + Reset to Defaults button.
* [ ] **Verification:** App runs cleanly in the Menu Bar, `Shift + F1` and `Shift + F2` trigger their respective capture callbacks, and updating either hotkey persists across restarts.

### Phase 2: Retina Screen Capture & Fullscreen Overlay

* [ ] Implement screen capture using `ScreenCaptureKit` (macOS 12.3+) with graceful permission check (`CGPreflightScreenCaptureAccess`). Capture full backing-pixel RGBA buffer and record display scale factor (`backingScaleFactor`).
* [ ] Create borderless topmost fullscreen `NSWindow` covering the display and display the captured frame with a 45% dark dim overlay (for Selected Area mode) or full-screen pre-selection (for Full Area mode).
* [ ] Press `Esc` to close the overlay and return to Menu Bar idle state.
* [ ] **Verification:** Triggering either hotkey instantly freezes the screen with crisp Retina rendering; `Esc` dismisses it with zero flicker.

### Phase 3: Pure Selection Engine & Floating UI

* [ ] Implement `core/geometry.blood` (normalized `Rect` in logical points + pixel conversion for Retina `2x`, 8 resize handles, drag-to-move, boundary clamping).
* [ ] Write unit + property-based tests (`std.Tape`) in `blood test` verifying:
  * Selection rectangle always stays within display bounds.
  * Toolbars never overflow screen edges regardless of selection size or position (including Full Area mode).
  * Hotkey config validation rejects duplicate bindings and round-trips cleanly.
* [ ] Render the un-dimmed selection cutout, dashed border, 8 resize handles, and `W × H` dimension badge.
* [ ] Render the vertical annotation toolbar and horizontal action toolbar with crisp vector icons, hover states, active states, and tooltips.
* [ ] **Verification:** Smooth drag-to-select, resize, move, and responsive toolbar positioning on all edges/corners and in Full Area mode.

### Phase 4: Annotation Tools & Undo/Redo

* [ ] Implement `core/annotation.blood` and `core/history.blood` (Undo/Redo stack).
* [ ] Implement anti-aliased software rasterization in `core/render.blood` (scaling stroke widths cleanly by `backingScaleFactor`) for:
  * Freehand Pen (smooth stroke with round caps/joins)
  * Straight Line & Arrow (with crisp filled arrowhead)
  * Rectangle (stroked)
  * Highlighter (alpha-blended thick stroke)
  * Text (inline typing cursor, Backspace, Return, color & size support)
* [ ] Implement Color Picker popover and Scroll Wheel / Trackpad stroke/font size adjustment.
* [ ] **Verification:** All 6 annotation tools draw crisply on Retina displays, `Cmd+Z` / `Cmd+Shift+Z` work reliably, and property tests pass for history invariants.

### Phase 5: Export (Clipboard & Save to File)

* [ ] Implement flattening: crop captured Retina buffer to selection `Rect` and composite all annotations onto it.
* [ ] **Copy (`Cmd+C` or Copy button):** Encode flattened RGBA buffer to PNG and write to `NSPasteboard.generalPasteboard` (`NSPasteboardTypePNG`), dismiss overlay, and show brief `"Copied to clipboard"` HUD toast.
* [ ] **Save (`Cmd+S` or Save button):** Open native `NSSavePanel`, encode flattened buffer to PNG or JPEG, and write to disk via `std.sys.Fs`.
* [ ] **Verification:** Pasting (`Cmd+V`) into Preview, Messages, Slack, or Notes produces a crisp Retina image; saved PNG opens cleanly in Preview.

### Phase 6: macOS Polish, Packaging & Edge Cases

* [ ] Smooth 60/120fps (ProMotion) rendering with zero flicker during dragging and drawing.
* [ ] Handle `Shift` modifier for straight lines/squares and `Cmd+A` to select the full screen.
* [ ] Ensure proper memory management / `CFRelease` / ARC cleanup across repeated captures (no memory leaks).
* [ ] Add a simple script/Makefile target to bundle the compiled binary + `Info.plist` into a proper `Pluck.app` macOS application bundle.

## 6. Agent Execution Guidelines

1. **Always check before running:** Run `blood check` and `blood test` after completing each module.
2. **Isolate `std.Unsafe`:** Never leak raw C pointers or macOS handles into `src/core/` or `src/app/`.
3. **Respect Retina Scaling:** Keep UI layout and mouse coordinates in logical **points**, and scale to physical **pixels** only when sampling/rasterizing the captured framebuffer.
4. **Prioritize Simplicity:** Match Lightshot's effortless workflow—instant capture → annotate → `Cmd+C` / `Cmd+S`, with just the Settings window needed for custom hotkeys.