<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Legbreak icon">

# Legbreak

**Quick video jobs on the Mac: trim, speed up, shrink and convert, in a few clicks.**

A small, native macOS app on top of [FFmpeg](https://ffmpeg.org). Drop in a screen recording, drag the trim handles,
pick a preset and press Convert. The queue does the rest.

[![CI](https://github.com/repalash/legbreak/actions/workflows/ci.yml/badge.svg)](https://github.com/repalash/legbreak/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-orange?logo=swift)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/full-dark.png">
  <img src="docs/screenshots/full.png" alt="Legbreak in the full layout: the queue in the sidebar, the video with a yellow trim frame over a filmstrip, and every setting in the inspector">
</picture>

</div>

## Features

- **Trim** with a filmstrip timeline and yellow handles, like QuickTime. Type exact times, or press
  <kbd>I</kbd> / <kbd>O</kbd> to set the start and end at the playhead.
- **Speed up** 1.5×, 2×, 4× or any speed from 0.1× to 100×, with the audio pitch kept.
- **Convert** to MP4, MOV or GIF with H.264, HEVC, the Mac's hardware encoders, or a lossless remux.
- **Shrink** by choosing the quality, a maximum resolution and the frame rate.
- **Remove audio or metadata** (date, location, device) in one click.
- **See and edit the FFmpeg command.** It updates as you change settings. Copy it to run in Terminal, or edit it and
  Legbreak runs your version.
- **Presets** for the jobs you repeat. A preset also remembers the save folder, the file-name suffix and whether to
  trash the original.
- **A queue** that converts one video at a time, with progress and time left.
- **Trash the original** when a conversion succeeds, or straight away without converting, when a recording needs a
  retake. Files only ever go to the Trash, never deleted.
- **Two layouts**: the full layout with a sidebar and inspector, and a compact one for quick jobs. Switch with
  <kbd>⌘1</kbd> / <kbd>⌘2</kbd>.
- **Safe by design.** Output goes to a temporary hidden file first, so nothing is overwritten, and errors are
  explained in plain words with FFmpeg's own message one click away.

## Compact layout

Everything for a quick job in one window: the settings beside the video, the queue along the top, and the FFmpeg
command underneath.

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/compact-dark.png">
  <img src="docs/screenshots/compact.png" width="720" alt="Legbreak in the compact layout: the queue as chips along the top, settings beside the video, the trim timeline and the editable FFmpeg command">
</picture>
</p>

Legbreak follows the system appearance; the screenshots here follow your GitHub theme.

## Install

1. Install FFmpeg with [Homebrew](https://brew.sh):

   ```bash
   brew install ffmpeg
   ```

2. Download `Legbreak.zip` from the [latest release](https://github.com/repalash/legbreak/releases/latest), unzip it,
   and drag **Legbreak.app** into **Applications**.
3. The app is open source but not notarized by Apple, so macOS blocks it the first time. Open it once from
   System Settings → Privacy & Security → **Open Anyway**, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Legbreak.app
   ```

Legbreak needs macOS 14 Sonoma or later, on Apple silicon or Intel.

## Ways to open videos

- Drag videos onto the window or the Dock icon, or press <kbd>⌘O</kbd>.
- Right-click a video in Finder → **Open With** → **Legbreak**.
- **Open every new screen recording automatically:** make a Folder Action for the folder your recordings land in,
  with a Run Shell Script step that passes input as arguments:

  ```bash
  for f in "$@"; do
    case "$(basename "$f")" in
      .*) ;;
      *.[mM][oO][vV]) open -a Legbreak "$f" ;;
    esac
  done
  ```

  Settings → Automation has a button that copies this script. Turn on **Start converting right away** in Settings →
  General, and a preset with **Trash original when done**, and recordings convert with no clicks at all.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Add videos | <kbd>⌘O</kbd> |
| Play / pause (click the video first) | <kbd>Space</kbd> |
| Set start / end at the playhead | <kbd>I</kbd> / <kbd>O</kbd>, or <kbd>⌘[</kbd> / <kbd>⌘]</kbd> |
| Step one frame | <kbd>←</kbd> / <kbd>→</kbd> |
| Convert | <kbd>⌘↩</kbd> |
| Convert all waiting | <kbd>⇧⌘↩</kbd> |
| Cancel | <kbd>⌘.</kbd> |
| Move original to Trash | <kbd>⌘⌫</kbd> |
| Show result in Finder | <kbd>⇧⌘R</kbd> |
| Compact / full layout | <kbd>⌘1</kbd> / <kbd>⌘2</kbd> |
| Show / hide inspector | <kbd>⌃⌘I</kbd> |

## When something goes wrong

Legbreak checks before converting and explains problems in plain words, with FFmpeg's own message behind a
**Details** button:

- the original was moved or deleted, even while it waited in the queue
- macOS blocks reading the file or saving to the folder (with a shortcut to Privacy Settings)
- the disk is full, the file is damaged or still being written, your FFmpeg lacks the chosen encoder, or an extra
  option is wrong

## Build from source

You need Xcode 15 or later, or the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/repalash/legbreak
cd legbreak
scripts/build.sh            # universal build in build/Legbreak.app
scripts/build.sh --native   # faster, this Mac's architecture only
```

Or open `Package.swift` in Xcode and run the **Legbreak** scheme.

### Tests

```bash
swift test                  # unit tests, plus the queue end to end with a stand-in FFmpeg
```

The FFmpeg command matrix runs every option combination through real FFmpeg and checks the results (works on Linux
too):

```bash
scripts/make-test-clips.sh /tmp/clips
swift run legbreak-matrix > /tmp/matrix.tsv
scripts/run-matrix.py /tmp/matrix.tsv /tmp/clips /tmp/out
```

### Project layout

| Path | What's there |
| --- | --- |
| `Sources/LegbreakCore` | Settings, presets and the FFmpeg command builder. Foundation only, so it builds on Linux. |
| `Sources/Legbreak` | The SwiftUI app: the queue, the player, the views. |
| `Sources/legbreak-matrix` | Prints the command matrix for `scripts/run-matrix.py`. |
| `Tests` | Unit tests for the core and an end-to-end test of the queue. |
| `scripts` | Build, test-clip, matrix, icon and screenshot scripts. |

### Screenshots

The screenshots above are made by the app itself: a debug build has a snapshot mode that loads demo videos and
renders its windows at 2×.

```bash
swift build
LEGBREAK_SNAPSHOTS=/tmp/shots LEGBREAK_DEMO=/path/to/videos .build/debug/Legbreak
scripts/frame-screenshots.py /tmp/shots docs/screenshots
```

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Legbreak runs the FFmpeg you install, and doesn't include or distribute it. FFmpeg is licensed
under the LGPL/GPL.
