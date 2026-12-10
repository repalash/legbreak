# QuickClip

A small Mac app for quick FFmpeg jobs: trim, speed up, drop audio, strip metadata, convert MOV → MP4/MOV/GIF,
with quality, encoder, resolution and frame-rate options, saved presets and a queue.

## Install

1. Install FFmpeg: `brew install ffmpeg`
2. Unzip `QuickClip.zip` and drag **QuickClip.app** into **Applications**.
3. The app isn't from the App Store, so the first time macOS blocks it. Either:
   - double-click it, then go to System Settings → Privacy & Security → **Open Anyway**, or
   - run `xattr -dr com.apple.quarantine /Applications/QuickClip.app` once in Terminal.

## Ways to open videos

- **Right-click a video in Finder → Open With → QuickClip** (works for any video, any folder)
- Drag videos onto the window or the Dock icon, or use ⌘O
- **Automatically when a recording appears:** replace your Folder Action's Run Shell Script with the script
  shown in QuickClip → Settings → "Open recordings automatically" (also below)

```bash
for f in "$@"; do
  case "$(basename "$f")" in
    .*) ;;
    *.[mM][oO][vV]) open -a QuickClip "$f" ;;
  esac
done
```

## Using it

- Each video gets the default preset (choose it in Settings, ⌘,). Change anything, then **Convert** (⌘↩).
- **Trim:** drag the two handles under the preview, or type times / click "Use Playhead".
- **Presets** menu: save the current settings as a preset, update or delete one. Presets also remember the
  output folder, file-name suffix and "move original to Trash".
- **Use for All Waiting** copies the current settings to every other waiting video.
- **Settings → Start converting right away** converts as soon as a file arrives, with no clicks.
- **Extra args** (Save section): add any FFmpeg options; the terminal button shows the exact command to copy.
- **Trash Original…** (bottom bar, or right-click a video in the list) moves the original to the Trash after
  a confirmation. Or tick "Move original to Trash when done" to do it automatically after a successful conversion.
- Clicking a "Converted" notification shows the file in Finder.

The original is only ever moved to the Trash (never deleted), and automatically only after the new file
finished successfully. Files are written under a temporary hidden name first, so an existing file is never
overwritten.

## When something goes wrong

QuickClip checks before converting and explains problems in plain words, with FFmpeg's own message behind
a **Details** button:

- the original was moved or deleted (for example by another script), even while it waits in the list
- macOS blocks reading the file or saving to the folder (with a shortcut to **Privacy Settings**)
- the save folder can't be written to, the disk is full, the file is damaged or still being written,
  your FFmpeg lacks the chosen encoder, or an extra option is wrong

## Build from source

Needs Xcode or the Command Line Tools (`xcode-select --install`):

```bash
./build.sh            # → build/QuickClip.app
```

Tests: `Tests/main.swift` (unit checks + FFmpeg command matrix, run with `Tests/run-matrix.py`) and
`Tests/QueueTest.swift` (the conversion queue end to end, with `Tests/fake-ffmpeg.sh`).
