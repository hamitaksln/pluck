<div align="center">

<img src="assets/AppIcon.png" width="112" alt="Pluck app icon">

# Pluck

**Capture, annotate and copy a screenshot without leaving what you're doing.**

A small native macOS menu bar app, inspired by Lightshot and written in [Blood](https://blood-lang.org/).

[**Download the latest release**](https://github.com/hamitaksln/pluck/releases/latest) · [Shortcuts](#shortcuts) · [Development](docs/DEVELOPMENT.md)

macOS 15+ · Apple Silicon

<a href="promo/pluck-intro.mp4"><img src="docs/images/intro.webp" width="820" alt="Pluck intro: a chart is selected, annotated with a highlight, box, arrow and text, copied, then pasted into a chat"></a>

<sub><a href="promo/pluck-intro.mp4">▶ Watch it with sound</a> (27 seconds)</sub>

</div>

## How it works

1. Press <kbd>⇧F1</kbd> or click the menu bar icon. The screen freezes and dims.
2. Drag to select an area, then adjust it with the handles.
3. Draw on it if you need to.
4. Press <kbd>⌘C</kbd> to copy or <kbd>⌘S</kbd> to save.

## Features

- **Draw right on the capture.** Pen, line, arrow, rectangle, highlighter and text, in nine colors, with undo and redo.
- **Capture an area or the whole display**, at full Retina resolution.
- **Copy or save.** Copy to the clipboard, or save as PNG or JPEG.
- **Set your own hotkeys.** They work from any app and need no Accessibility permission.
- **Stays out of the way.** Pluck lives in the menu bar, with no Dock icon.
- **Ready when you log in.** Pluck starts at login by default. You can turn this off in Settings.

## Screenshots

<div align="center">

<img src="docs/images/annotate.png" width="820" alt="Pluck's capture overlay: a selected chart annotated with an arrow, a box, text and a highlight, next to the drawing toolbar">

</div>

| Select an area | Pick a color |
|:---:|:---:|
| <img src="docs/images/select.png" alt="Dimmed screen with a Select area hint"> | <img src="docs/images/colors.png" alt="Color palette with nine swatches open beside the toolbar"> |
| **Add text** | **Capture the full display** |
| <img src="docs/images/text.png" alt="Typing a text annotation inside the selection"> | <img src="docs/images/full-area.png" alt="Whole display selected with the toolbars docked inside"> |

<div align="center">

**Choose your own hotkeys**

<img src="docs/images/settings.png" width="440" alt="Settings window with shortcuts for Capture Selected Area and Capture Full Area, and a Launch Pluck at login checkbox">

</div>

<sub>The overlay images are drawn by Pluck's own renderer over a demo desktop.</sub>

## Install

1. Download the `.dmg` from the [latest release](https://github.com/hamitaksln/pluck/releases/latest), open it and drag **Pluck** into **Applications**.
2. Open Pluck. macOS will block the first launch because the app isn't notarized by Apple. Click **Done**.
3. Go to **System Settings → Privacy & Security**, scroll to **Security** and click **Open Anyway**. You only do this once per installed copy.
4. Allow Pluck under **Privacy & Security → Screen & System Audio Recording**, then relaunch it.

<details>
<summary>Prefer the terminal for steps 2 and 3?</summary>

```sh
xattr -dr com.apple.quarantine /Applications/Pluck.app
open /Applications/Pluck.app
```

</details>

**Permission is on, but capture still doesn't work?** If you upgraded from an older build, turn Pluck's Screen Recording switch off and on once, then relaunch.

## Shortcuts

### Capture

| Action | Shortcut |
|---|---|
| Capture an area | <kbd>⇧F1</kbd> or click the menu bar icon |
| Capture the full display | <kbd>⇧F2</kbd> |
| Open the menu | Right-click the menu bar icon |

To change the two capture hotkeys, right-click the menu bar icon and choose **Settings…**.

### While capturing

| Action | Shortcut |
|---|---|
| Pen, Line, Arrow | <kbd>P</kbd> <kbd>L</kbd> <kbd>A</kbd> |
| Rectangle, Highlighter, Text | <kbd>R</kbd> <kbd>H</kbd> <kbd>T</kbd> |
| Snap a line or arrow to 15°, or draw a square | Hold <kbd>⇧</kbd> while dragging |
| Change stroke width or text size | Scroll with a tool active |
| Finish text | <kbd>Return</kbd> or click outside it |
| Move the selection | Drag inside it with no tool active (click the active tool to turn it off) |
| Select the full display | <kbd>⌘A</kbd> |
| Undo / Redo | <kbd>⌘Z</kbd> / <kbd>⇧⌘Z</kbd> |
| Copy | <kbd>⌘C</kbd> |
| Save | <kbd>⌘S</kbd> |
| Cancel | <kbd>Esc</kbd> |

<kbd>⌃</kbd> works in place of <kbd>⌘</kbd> for these too.

## Known limitations

- Pluck captures the display your pointer is on, not several displays at once.
- Text annotations support basic Latin characters only. Accented letters, emoji and other scripts appear as `?`.
- Colors are limited to the nine in the palette.

## Build from source

You need Blood `0.0.28` and Clang 16 or later with a matching macOS SDK.

```sh
git clone https://github.com/hamitaksln/pluck.git
cd pluck
make app
open build/Pluck.app
```

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for toolchain setup, tests, architecture and design notes.

## License

Pluck is released under the [MIT License](LICENSE).
