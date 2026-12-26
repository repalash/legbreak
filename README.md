<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Legbreak icon">

# Legbreak

**Quick video jobs on the Mac, iPhone and iPad: trim, speed up, shrink and convert, in a few taps.**

A small, native app for screen recordings and other clips. On the Mac it runs [FFmpeg](https://ffmpeg.org): drop in
a recording, drag the trim handles, pick a preset and press Convert. On iPhone and iPad it uses Apple's own video
engine, straight from your Photos.

[![CI](https://github.com/repalash/legbreak/actions/workflows/ci.yml/badge.svg)](https://github.com/repalash/legbreak/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![iOS 17+](https://img.shields.io/badge/iOS-17%2B-black?logo=apple)
![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-orange?logo=swift)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/full-dark.png">
  <img src="docs/screenshots/full.png" alt="Legbreak in the full layout: the queue in the sidebar, the video with a yellow trim frame over a filmstrip, and every setting in the inspector">
</picture>

</div>

## Features

- **Trim** with a filmstrip timeline and yellow handles, like QuickTime. Type exact times, or press
  <kbd>I</kbd> / <kbd>O</kbd> to set the start and end at the playhead.
- **Crop** by dragging the edges or corners of a frame over the video, freely or at 1:1, 16:9, 9:16, 4:3 or 3:4.
- **Frame-accurate:** see the exact time and frame number while you scrub, step frame by frame, and type the start
  and end as a time, a frame number or a timecode.
- **Remove parts** from the middle: mark one or more sections and they're cut out, with the rest joined back
  together. Preview playback already skips them.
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

## iPhone and iPad

Legbreak for iOS opens on your latest screen recording: tap **Edit**, drag the yellow trim handles, and tap
**Export**. To take out a section in the middle, use the **Cut** tool: **Remove Part** marks a red section at the
playhead; drag its edges, add as many as you like, and tap × on one to bring it back. The **Crop** tool puts a
frame over the video to drag. Under the video, ◀ ▶ step one frame, and tapping the time switches it between a
time, a frame number and a timecode. The tool bar along the bottom sets the speed, the format (MP4, MOV or GIF), the size, the sound and the
quality, and remembers your choices for next time. The new video is saved to Photos and ready to share, and the
original can go to Recently Deleted in the same step, or straight away if you just want a retake.

<p align="center">
<img src="docs/screenshots/ios/1-home.png" width="24%" alt="Home: the latest recording as a big card with an Edit button, and earlier videos in a grid">
<img src="docs/screenshots/ios/2-cut.png" width="24%" alt="The full-screen editor: two removed parts in red on the filmstrip, the exact time and frame, and a tool bar">
<img src="docs/screenshots/ios/3-crop.png" width="24%" alt="The Crop tool: a frame with corner handles and a thirds grid over the video, with aspect ratio chips">
<img src="docs/screenshots/ios/4-speed.png" width="24%" alt="The Speed tool set to 2×, with the new length at the top">
</p>

It uses AVFoundation instead of FFmpeg, so encoding runs on the phone's media engine and there's nothing extra to
install. It does trimming, speed changes with the pitch kept, H.264 or HEVC, a maximum resolution, the frame rate,
removing audio and metadata, a lossless "Original" copy, and GIFs. The editable FFmpeg command is Mac-only.

### Put it on your iPhone

Legbreak isn't on the App Store, so you build it onto your phone with Xcode. It's free: a paid developer account
isn't needed.

1. On a Mac with Xcode 16 or later, open `iOS/Legbreak.xcodeproj`.
2. Select the **LegbreakMobile** target → **Signing & Capabilities**, and choose your Apple ID as the **Team**
   (Xcode → Settings → Accounts to add it). If Xcode says the bundle identifier is taken, change
   `com.repalash.legbreak` to something of your own, like `com.yourname.legbreak`.
3. Plug in your iPhone, pick it as the run destination, and press <kbd>⌘R</kbd>.
4. The first time, allow it on the phone: Settings → General → VPN & Device Management → your Apple ID → Trust,
   and turn on Developer Mode if asked (Settings → Privacy & Security).

With a free Apple ID the app keeps working for 7 days; build it again to renew. With a paid developer account it
lasts a year, and you can share it with friends through TestFlight.

## Install on the Mac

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
| Remove a part at the playhead | <kbd>X</kbd>, or <kbd>⌥⌘X</kbd> |
| Step one frame | <kbd>←</kbd> / <kbd>→</kbd>, or the ◀ ▶ buttons under the timeline |
| Crop | <kbd>⌥⌘C</kbd>, or the Crop button on the video |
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

You need Xcode 15 or later, or the Command Line Tools (`xcode-select --install`), for the Mac app, and Xcode 16
or later for the iOS app.

```bash
git clone https://github.com/repalash/legbreak
cd legbreak
scripts/build.sh            # universal build in build/Legbreak.app
scripts/build.sh --native   # faster, this Mac's architecture only
```

Or open `Package.swift` in Xcode and run the **Legbreak** scheme.

### Tests

```bash
swift test                  # unit tests, the AVFoundation engine, and the Mac queue end to end
```

Build the iOS app for the simulator from the command line:

```bash
cd iOS
xcodebuild -project Legbreak.xcodeproj -scheme "Legbreak iOS" \
  -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO build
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
| `Sources/LegbreakEngine` | The AVFoundation export engine used by the iPhone and iPad app. |
| `Sources/Legbreak` | The Mac app: the queue, the player, the views. |
| `iOS/` | The iPhone and iPad app (`Legbreak.xcodeproj`), built on the core and the engine. |
| `Sources/legbreak-matrix` | Prints the command matrix for `scripts/run-matrix.py`. |
| `Tests` | Unit tests for the core and an end-to-end test of the queue. |
| `scripts` | Build, test-clip, matrix, icon and screenshot scripts. |
| `store` | The App Store text, cover, and captioned screenshots in Apple's sizes. |

### Screenshots

The Mac screenshots are made by the app itself: a debug build has a snapshot mode that loads demo videos and
renders its windows at 2×. The iPhone ones come from the simulator (`xcrun simctl io booted screenshot`), with the
debug launch arguments `-LegbreakAllVideos`, `-LegbreakOpenFirst`, `-LegbreakTrim`, `-LegbreakTool speed`,
`-LegbreakAutoExport` and `-LegbreakAutoDone`.

```bash
swift build
LEGBREAK_SNAPSHOTS=/tmp/shots LEGBREAK_DEMO=/path/to/videos .build/debug/Legbreak
scripts/frame-screenshots.py /tmp/shots docs/screenshots
scripts/frame-screenshots.py /tmp/ios-shots docs/screenshots/ios 3 55
```

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Legbreak runs the FFmpeg you install, and doesn't include or distribute it. FFmpeg is licensed
under the LGPL/GPL.
