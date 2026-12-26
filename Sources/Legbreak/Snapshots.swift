#if DEBUG
import SwiftUI
import AVFoundation
import LegbreakCore

/// Renders the README screenshots at 2× with demo videos, in debug builds only:
///   LEGBREAK_SNAPSHOTS=out-dir LEGBREAK_DEMO=videos-dir swift run Legbreak
/// The real views are hosted in a window that draws at 2×, so the images are sharp on any Mac.
@MainActor
enum Snapshots {
    static var isActive: Bool { ProcessInfo.processInfo.environment["LEGBREAK_SNAPSHOTS"] != nil }

    static func run() {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LEGBREAK_SNAPSHOTS"], let demo = env["LEGBREAK_DEMO"] else { return }
        let outDir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        Task { await shoot(outDir: outDir, demo: URL(fileURLWithPath: demo)) }
    }

    private static func shoot(outDir: URL, demo: URL) async {
        for key in ["compactLayout", "showInspector", "showCommand", "presets", "defaultPresetID", "autoStart"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Keep FFmpeg's status real; the jobs below are staged so nothing runs
        let store = AppStore.shared
        let names = ["Product Launch", "Screen Recording 2026-12-10 at 14.32.08", "Mountain Sunset", "Ocean Drone"]
        store.add(names.map { demo.appendingPathComponent($0 + ".mov") })
        await waitUntil { store.jobs.count == names.count && store.jobs.allSatisfy { $0.media.duration != nil } }
        // Hide the normal window; the snapshot window takes its place
        for w in NSApp.windows where !(w is SnapshotWindow) { w.orderOut(nil) }

        let done = store.jobs[0], running = store.jobs[1], sunset = store.jobs[2], ocean = store.jobs[3]
        done.status = .done
        done.progress = 1
        done.output = demo.appendingPathComponent("Product Launch.mp4")
        done.outputSize = done.inputSize * 37 / 100
        running.status = .running
        running.progress = 0.42
        running.startedAt = Date().addingTimeInterval(-52)
        if let small = store.presets.first(where: { $0.name == "Small for sharing" }) {
            sunset.presetID = small.id
            sunset.settings = small.settings
        }
        sunset.settings.speed = 1.5
        sunset.trimStart = 1.8
        sunset.trimEnd = 9.6
        sunset.cuts = [Cut(start: 3.4, end: 4.3), Cut(start: 6.6, end: 7.3)]

        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let suffix = dark ? "-dark" : ""

            // Full layout
            cropEditing = false
            UserDefaults.standard.set(false, forKey: "compactLayout")
            UserDefaults.standard.set(true, forKey: "showInspector")
            store.selection = sunset.id
            await capture(size: NSSize(width: 1280, height: 800), to: outDir.appendingPathComponent("full\(suffix).png"),
                          playhead: 5.4)

            // Compact layout
            UserDefaults.standard.set(true, forKey: "compactLayout")
            UserDefaults.standard.set(true, forKey: "showCommand")
            if !store.presets.contains(where: { $0.name == "Screen recordings" }) {
                var s = ConversionSettings()
                s.crf = 22
                s.trashOriginal = true
                s.stripMetadata = true
                store.addPreset(name: "Screen recordings", settings: s)
            }
            if let rec = store.presets.first(where: { $0.name == "Screen recordings" }) {
                ocean.presetID = rec.id
                ocean.settings = rec.settings
            }
            ocean.trimStart = 0.6
            ocean.trimEnd = 8.2
            ocean.crop = CropRect(x: 0.18, y: 0.08, width: 0.56, height: 0.84)
            cropEditing = true
            store.selection = ocean.id
            await capture(size: NSSize(width: 880, height: 790), to: outDir.appendingPathComponent("compact\(suffix).png"),
                          playhead: 3.2)
        }
        // Settings panes, for checking them (the README doesn't show these)
        NSApp.appearance = NSAppearance(named: .aqua)
        let panes: [(String, AnyView, CGFloat)] = [
            ("general", AnyView(GeneralSettings()), 270), ("presets", AnyView(PresetSettings()), 400),
            ("ffmpeg", AnyView(FFmpegSettings()), 300), ("automation", AnyView(AutomationSettings()), 380),
        ]
        for (name, view, height) in panes {
            await capture(size: NSSize(width: 520, height: height), to: outDir.appendingPathComponent("settings-\(name).png"),
                          playhead: 0, root: AnyView(view.frame(width: 520)))
        }
        print("Snapshots written to \(outDir.path)")
        exit(0)
    }

    static var playhead: Double = 0
    static var cropEditing = false

    private static func capture(size: NSSize, to url: URL, playhead: Double, root: AnyView? = nil) async {
        Self.playhead = playhead
        let window = SnapshotWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        let controller = NSHostingController(rootView: (root ?? AnyView(ContentView()))
            .environment(AppStore.shared)
            .environment(\.controlActiveState, .key))
        controller.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = controller
        window.toolbarStyle = .unified
        window.setContentSize(size)
        pretendActive()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            NotificationCenter.default.post(name: name, object: window)   // so the toolbar draws as active too
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        window.setContentSize(size)   // switching layouts may have resized it
        try? await Task.sleep(nanoseconds: 2_000_000_000)

        let view = window.contentView!.superview!
        view.layoutSubtreeIfNeeded()
        let scale: CGFloat = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                                   pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
        window.contentViewController = nil
    }

    /// Controls draw in their inactive style unless the app is frontmost, which a snapshot run never is.
    private static var swizzled = false
    private static func pretendActive() {
        guard !swizzled, let method = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive))
        else { return }
        swizzled = true
        let block: @convention(block) (NSApplication) -> Bool = { _ in true }
        method_setImplementation(method, imp_implementationWithBlock(block))
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    }

    private static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
}

/// A window whose views draw at 2×, whatever the screen.
final class SnapshotWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
    // Draw as the active window: blue buttons, dark text
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

/// The video frame at the playhead, drawn over the player in snapshots (the player's video layer can't be captured).
struct SnapshotPoster: View {
    let url: URL
    let time: Double
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .task {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1920, height: 1920)
            image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        }
    }
}
#endif
