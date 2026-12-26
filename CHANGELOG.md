# Changelog

## 1.1.0

### Added
- **A new icon**: a cricket ball sliced by the app's yellow playhead. A leg break is the ball that turns, and the
  stitches double as film perforations. It's a layered Liquid Glass icon on iOS and macOS 26, with dark, clear and
  tinted looks.
- Bigger pictures on the iPad's home screen.
- iPhone and iPad: a `store-legbreak` link, which only opens the app, so an app store can show an Open button.
- App Store text, a cover and captioned screenshots, in `store/`.

### Fixed
- Mac: the crop controls no longer cover the frame's corners. They're in a row below the video.
- The big play button hides once you've moved, so it doesn't cover the frame you're looking at.

## 1.0.0

The first open-source release, renamed from QuickClip to Legbreak.

### Added
- **Crop** by dragging a frame over the video (corners, edges, or the whole frame), free or at a fixed aspect
  ratio, on the Mac and iPhone. Resizing applies to the cropped picture.
- **Frame-accurate editing**: the exact time and frame number while scrubbing, frame-by-frame stepping, and start
  and end times as a time, a frame number or a timecode (hh:mm:ss:ff).
- **Remove parts** from the middle of a video, as many as you like, on the Mac and on iPhone. They show as red
  sections on the timeline that you can resize or bring back, and preview playback skips them. On the Mac, press X
  or click Remove Part; on iPhone, use the Cut tool.
- **Legbreak for iPhone and iPad**: opens on your latest screen recording, with a full-screen editor in the style
  of Photos (filmstrip trimmer, and a tool bar for speed, format, size, sound and quality); export to Photos or share. It can move the original to Recently Deleted after exporting, or without exporting.
  Built on a new AVFoundation export engine (`LegbreakEngine`), so it needs no FFmpeg.
- A compact layout with the settings beside the video and the queue along the top, plus the full layout with a
  sidebar and inspector. Switch with ⌘1 / ⌘2 or the toolbar button.
- An editable FFmpeg command panel: copy the exact command, or edit it and Legbreak runs your version.
- **Trash Original** next to Convert, to move a recording to the Trash without converting it (⌘⌫). It asks first,
  with a "Don't ask again" option.
- A filmstrip trim timeline with QuickTime-style handles, keyboard trimming (I / O, ⌘[ / ⌘]) and frame stepping.
- Time left for the running conversion, and how much smaller the result is.
- Tabbed Settings: General, Presets (rename, duplicate, set the default), FFmpeg and Automation.
- A Swift package with a Foundation-only core, unit tests, an end-to-end queue test, CI and release workflows.

### Changed
- A native redesign: grouped-form inspector, sidebar queue with thumbnails, and a bottom bar with the status and
  actions.
