# Changelog

## Unreleased

The first open-source release, renamed from QuickClip to Legbreak.

### Added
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
