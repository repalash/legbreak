import SwiftUI
import AVKit
import LegbreakCore

/// The editor's player: current time, play state, and playing only inside the trimmed part.
@MainActor
@Observable
final class Playback {
    let player = AVPlayer()
    private(set) var current: Double = 0
    private(set) var isPlaying = false

    /// The trimmed range; playback stops at its end and restarts from its start.
    @ObservationIgnored var range: () -> ClosedRange<Double> = { 0...0 }
    /// Parts to jump over while playing.
    @ObservationIgnored var cuts: () -> [Cut] = { [] }
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var rateObservation: NSKeyValueObservation?

    func load(_ url: URL) {
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1.0 / 30, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        rateObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    func unload() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        rateObservation = nil
        player.replaceCurrentItem(with: nil)
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        current = t
        if player.rate > 0, t >= range().upperBound - 0.01 { player.pause() }
        if player.rate > 0, let cut = Timeline.cut(at: t, in: cuts()) {
            player.seek(to: CMTime(seconds: cut.end, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func seek(_ t: Double) {
        current = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            return
        }
        let r = range()
        if current < r.lowerBound - 0.01 || current >= r.upperBound - 0.05 { seek(r.lowerBound) }
        player.play()
    }

    func step(_ frames: Int) {
        player.pause()
        player.currentItem?.step(byCount: frames)
    }
}

/// AVPlayerView without controls, which takes keyboard focus when clicked:
/// Space plays and pauses, I and O set the trim, X removes a part at the playhead, ← and → step a frame.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    var onKey: (PlayerKey) -> Void

    enum PlayerKey { case playPause, markIn, markOut, removePart, stepBack, stepForward }

    func makeNSView(context: Context) -> KeyPlayerView {
        let view = KeyPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = false
        view.onKey = onKey
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: KeyPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        view.onKey = onKey
    }

    final class KeyPlayerView: AVPlayerView {
        var onKey: ((PlayerKey) -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            onKey?(.playPause)
        }

        override func keyDown(with event: NSEvent) {
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let key = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first else {
                return super.keyDown(with: event)
            }
            switch Int(key.value) {
            case 0x20: onKey?(.playPause)
            case Int(("i" as UnicodeScalar).value): onKey?(.markIn)
            case Int(("o" as UnicodeScalar).value): onKey?(.markOut)
            case Int(("x" as UnicodeScalar).value): onKey?(.removePart)
            case NSLeftArrowFunctionKey: onKey?(.stepBack)
            case NSRightArrowFunctionKey: onKey?(.stepForward)
            default: super.keyDown(with: event)
            }
        }
    }
}
