# Contributing to Legbreak

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

Open an [issue](https://github.com/repalash/legbreak/issues/new/choose) with:

- what you did, what you expected, and what happened
- your macOS version, Mac (Apple silicon or Intel) and `ffmpeg -version`
- the FFmpeg command (the **FFmpeg Command** panel has a Copy button) and the text behind **Details**, if a
  conversion failed

## Making a change

1. Fork the repository and create a branch.
2. Build and run: `scripts/build.sh --native && open build/Legbreak.app`, or open `Package.swift` in Xcode.
3. Run the tests: `swift test`. If you changed how commands are built, also run the FFmpeg matrix (see the README).
4. Open a pull request that says what changed and why. Include a screenshot for UI changes.

## Guidelines

- **Native first.** Use standard SwiftUI and AppKit controls and system colors, so the app looks right in light and
  dark mode and follows the user's accent color and accessibility settings.
- **Keep the core testable.** Anything that turns settings into FFmpeg arguments belongs in `LegbreakCore`, which
  only uses Foundation and has unit tests. Add a test for new options, and a case in `Sources/legbreak-matrix` if it
  changes the command.
- **Never lose a file.** Write output to a temporary name and move it into place when FFmpeg succeeds. Originals only
  ever go to the Trash, and only when asked.
- **Explain errors in plain words.** Map FFmpeg's message to something a person can act on (see
  `AppStore.explain`), and keep the raw text behind Details.
- Match the existing code style: 4-space indentation, lines up to about 120 characters, and short comments that say
  *why*.

## Releases

Maintainers tag a version (`git tag v1.2.0 && git push --tags`). The release workflow builds a universal,
ad-hoc signed `Legbreak.zip` and attaches it to a GitHub release.

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE), and to follow
the [Code of Conduct](CODE_OF_CONDUCT.md).
