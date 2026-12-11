import SwiftUI
import AVFoundation
import LegbreakCore
import LegbreakEngine

/// Full-screen, dark edit mode like Photos: the video, a trimmer, and a tool bar along the bottom.
struct EditorView: View {
    let clip: Clip
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var asset: AVAsset?
    @State private var loadError: String?
    @State private var player = AVPlayer()
    @State private var playing = false
    @State private var duration: Double = 0
    @State private var aspect: CGFloat = 9 / 16
    @State private var current: Double = 0
    @State private var trimStart: Double = 0
    @State private var trimEnd: Double = 0
    @State private var cuts: [Cut] = []
    @State private var selectedCut: Cut.ID?
    @State private var settings = ConversionSettings()
    @State private var tool: Tool = .speed
    @State private var confirmDelete = false
    @State private var job: ExportJob?
    @State private var observer: Any?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            video
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 8)
            if let asset, duration > 0 {
                transport
                TrimTimeline(asset: asset, duration: duration, start: $trimStart, end: $trimEnd, cuts: $cuts,
                             selectedCut: $selectedCut, current: current, onSeek: seek)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
            }
            ToolPanel(tool: tool, settings: $settings, canDeleteOriginal: clip.asset != nil,
                      cuts: $cuts, selectedCut: $selectedCut, removePart: removePartAtPlayhead)
                .frame(height: 64)
                .padding(.top, 10)
            ToolBar(tool: $tool, settings: settings, cutCount: cuts.count)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay { if let job { ExportOverlay(job: job, close: { self.job = nil }, finish: { dismiss() }) } }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .statusBarHidden(job == nil ? false : true)
        .confirmationDialog("Delete this recording without exporting it?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Recording", role: .destructive) {
                Task { if await library.deleteOriginal(clip) { dismiss() } }
            }
        } message: {
            Text("It goes to Recently Deleted in Photos, where you can get it back for 30 days.")
        }
        .task { await load() }
        .onAppear { settings = library.settings }
        .onDisappear {
            player.pause()
            if let observer { player.removeTimeObserver(observer) }
            observer = nil
        }
        .onChange(of: settings) { _, new in library.settings = new }
        .sensoryFeedback(.selection, trigger: tool)
        #if DEBUG
        .onChange(of: job?.state) { _, state in
            // For screenshots: `-LegbreakAutoDone` closes the editor once the export is saved
            if state == .done, ProcessInfo.processInfo.arguments.contains("-LegbreakAutoDone") { dismiss() }
        }
        #endif
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Button("Cancel") { dismiss() }
                .foregroundStyle(.white)
            Spacer()
            VStack(spacing: 1) {
                Text(lengthSummary)
                    .font(.headline.monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.default, value: lengthSummary)
                Text(clip.created?.formatted(.dateTime.month(.abbreviated).day()) ?? clip.title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .lineLimit(1)
            .foregroundStyle(.white)
            Spacer()
            if clip.asset != nil {
                Button { confirmDelete = true } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .foregroundStyle(.white)
                .accessibilityLabel("Delete Original")
            }
            Button(action: startExport) {
                Text("Export")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(.yellow, in: Capsule())
            }
            .disabled(asset == nil || trimEnd - trimStart < 0.1)
            .opacity(asset == nil ? 0.5 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(height: 52)
    }

    // MARK: Video

    private var video: some View {
        ZStack {
            if asset != nil {
                PlayerSurface(player: player)
                    .aspectRatio(aspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .background(.ultraThinMaterial, in: Circle())
                            .opacity(playing ? 0 : 1)
                            .scaleEffect(playing ? 0.8 : 1)
                            .animation(.easeOut(duration: 0.2), value: playing)
                            .allowsHitTesting(false)
                    }
                    .onTapGesture(perform: togglePlay)
                    .padding(.horizontal, 16)
            } else if let loadError {
                ContentUnavailableView("Couldn't Open the Video", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else {
                ProgressView().tint(.white)
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button(action: togglePlay) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(.white)
            .accessibilityLabel(playing ? "Pause" : "Play")
            Text(TimeFormat.string(current))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.white)
            Spacer()
            Text("\(TimeFormat.string(trimStart)) – \(TimeFormat.string(trimEnd))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 16)
    }

    private var keptLength: Double {
        Timeline.length(Timeline.kept(start: trimStart, end: trimEnd, cuts: cuts))
    }

    private var lengthSummary: String {
        guard duration > 0 else { return " " }
        let kept = keptLength
        let out = VideoExporter.isPassthrough(settings, cuts: cuts) ? kept : kept / max(0.1, settings.speed)
        if abs(out - kept) > 0.05 { return "\(TimeFormat.short(kept)) → \(TimeFormat.short(out))" }
        return TimeFormat.short(kept)
    }

    // MARK: Playback

    private func togglePlay() {
        if playing {
            player.pause()
        } else {
            if current < trimStart || current >= trimEnd - 0.05 { seek(trimStart) }
            player.play()
        }
    }

    private func seek(_ t: Double) {
        player.pause()
        current = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func load() async {
        guard asset == nil else { return }
        do {
            let loaded = try await library.avAsset(for: clip)
            let length = try await loaded.load(.duration).seconds
            if let track = try await loaded.loadTracks(withMediaType: .video).first {
                let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                let box = CGRect(origin: .zero, size: size).applying(transform)
                if box.height != 0 { aspect = abs(box.width / box.height) }
            }
            duration = length
            trimEnd = length
            asset = loaded
            player.replaceCurrentItem(with: AVPlayerItem(asset: loaded))
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1.0 / 30, preferredTimescale: 600),
                                                      queue: .main) { time in
                MainActor.assumeIsolated {
                    playing = player.rate > 0
                    guard playing else { return }
                    current = time.seconds
                    // Jump over removed parts
                    if let cut = Timeline.cut(at: current, in: cuts) {
                        player.seek(to: CMTime(seconds: cut.end, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    // Play only the kept part
                    if current >= trimEnd - 0.02 {
                        player.pause()
                        playing = false
                    }
                }
            }
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-LegbreakTool"), i + 1 < args.count, let t = Tool(rawValue: args[i + 1]) { tool = t }
            if args.contains("-LegbreakTrim") || args.contains("-LegbreakAutoExport") {
                trimStart = min(1.4, length / 5)
                trimEnd = max(trimStart + 0.5, length - 2.2)
                seek(trimStart + (trimEnd - trimStart) * 0.4)
            }
            if args.contains("-LegbreakCuts") {
                let a = Cut(start: length * 0.32, end: length * 0.42), b = Cut(start: length * 0.6, end: length * 0.68)
                cuts = [a, b]
                selectedCut = b.id
                tool = .cut
                current = length * 0.5
                player.seek(to: CMTime(seconds: current, preferredTimescale: 600))
            }
            if args.contains("-LegbreakAutoExport") { startExport() }
            #endif
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startExport() {
        guard let asset else { return }
        player.pause()
        withAnimation(.spring(duration: 0.35)) {
            job = library.export(clip, asset: asset, settings: settings,
                                 trimStart: trimStart, trimEnd: trimEnd >= duration - 0.01 ? nil : trimEnd, cuts: cuts)
        }
    }

    /// Marks a part around the playhead for removal; its edges can then be dragged.
    private func removePartAtPlayhead() {
        let t = min(max(current, trimStart), trimEnd)
        if let existing = Timeline.cut(at: t, in: cuts) {
            selectedCut = existing.id
            return
        }
        let half = max(0.25, min(1, (trimEnd - trimStart) * 0.08))
        var start = max(trimStart, t - half), end = min(trimEnd, t + half)
        if let before = cuts.filter({ $0.end <= t }).map(\.end).max() { start = max(start, before) }
        if let after = cuts.filter({ $0.start >= t }).map(\.start).min() { end = min(end, after) }
        guard end - start >= 0.1 else { return }
        let cut = Cut(start: start, end: end)
        withAnimation(.snappy(duration: 0.2)) {
            cuts.append(cut)
            selectedCut = cut.id
        }
    }
}

// MARK: - Tools

enum Tool: String, CaseIterable, Identifiable {
    case cut, speed, format, size, sound, quality, more
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .cut: return "scissors"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .format: return "film"
        case .size: return "arrow.up.left.and.arrow.down.right"
        case .sound: return "speaker.wave.2"
        case .quality: return "sparkles"
        case .more: return "ellipsis"
        }
    }

    /// What the tool bar shows under the icon: the current value when it isn't the default.
    func label(for s: ConversionSettings, cuts: Int = 0) -> String {
        switch self {
        case .cut: return cuts == 0 ? "Cut" : "\(cuts) Cut\(cuts == 1 ? "" : "s")"
        case .speed: return s.speed == 1 ? "Speed" : FFmpegCommand.num(s.speed) + "×"
        case .format: return s.format.label
        case .size: return s.maxHeight == 0 ? "Size" : "\(s.maxHeight)p"
        case .sound: return s.removeAudio || s.format == .gif ? "Muted" : "Sound"
        case .quality:
            switch s.codec {
            case .copy: return "Original"
            case .hevc, .hevcHardware: return "HEVC"
            default: return "H.264"
            }
        case .more: return "More"
        }
    }
}

private struct ToolBar: View {
    @Binding var tool: Tool
    let settings: ConversionSettings
    let cutCount: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Tool.allCases) { t in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { tool = t }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: t == .sound && (settings.removeAudio || settings.format == .gif) ? "speaker.slash" : t.symbol)
                            .font(.system(size: 19, weight: .medium))
                            .frame(height: 22)
                        Text(t.label(for: settings, cuts: cutCount))
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(tool == t ? Color.yellow : .white.opacity(0.7))
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue.capitalized)
                .accessibilityValue(t.label(for: settings, cuts: cutCount))
                .accessibilityAddTraits(tool == t ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }
}

/// The choices for the selected tool, as a row of chips.
private struct ToolPanel: View {
    let tool: Tool
    @Binding var settings: ConversionSettings
    let canDeleteOriginal: Bool
    @Binding var cuts: [Cut]
    @Binding var selectedCut: Cut.ID?
    var removePart: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chips
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .id(tool)
        .transition(.opacity)
    }

    @ViewBuilder
    private var chips: some View {
        switch tool {
        case .cut:
            Chip("Remove Part", symbol: "scissors", selected: false, action: removePart)
            if let id = selectedCut, cuts.contains(where: { $0.id == id }) {
                Chip("Restore Part", symbol: "arrow.uturn.backward", selected: false) {
                    withAnimation(.snappy(duration: 0.2)) {
                        cuts.removeAll { $0.id == id }
                        selectedCut = nil
                    }
                }
            }
            if cuts.count > 1 {
                Chip("Restore All", selected: false) {
                    withAnimation(.snappy(duration: 0.2)) {
                        cuts = []
                        selectedCut = nil
                    }
                }
            }
        case .speed:
            ForEach([0.5, 1, 1.5, 2, 4], id: \.self) { v in
                Chip(FFmpegCommand.num(v) + "×", selected: settings.speed == v) { set { $0.speed = v } }
            }
        case .format:
            ForEach(OutputFormat.allCases) { f in
                Chip(f.label, selected: settings.format == f) { set { $0.format = f } }
            }
        case .size:
            Chip("Original", selected: settings.maxHeight == 0) { set { $0.maxHeight = 0 } }
            ForEach(settings.format == .gif ? [720, 480, 360, 240] : [2160, 1080, 720, 480], id: \.self) { h in
                Chip("\(h)p", selected: settings.maxHeight == h) { set { $0.maxHeight = h } }
            }
        case .sound:
            Chip("Keep Sound", symbol: "speaker.wave.2.fill", selected: !settings.removeAudio && settings.format != .gif) {
                set { $0.removeAudio = false }
            }
            .disabled(settings.format == .gif)
            Chip("Mute", symbol: "speaker.slash.fill", selected: settings.removeAudio || settings.format == .gif) {
                set { $0.removeAudio = true }
            }
        case .quality:
            Chip("Original", selected: settings.codec == .copy) { set { $0.codec = .copy } }
                .disabled(settings.format == .gif)
            Chip("H.264", selected: [.h264, .h264Hardware].contains(settings.codec)) { set { $0.codec = .h264 } }
            Chip("HEVC · Smaller", selected: [.hevc, .hevcHardware].contains(settings.codec)) { set { $0.codec = .hevc } }
        case .more:
            @Bindable var library = library
            Chip("Save to Photos", symbol: library.saveToPhotos ? "checkmark" : nil, selected: library.saveToPhotos) {
                library.saveToPhotos.toggle()
            }
            Chip("Remove Info", symbol: settings.stripMetadata ? "checkmark" : nil, selected: settings.stripMetadata) {
                set { $0.stripMetadata.toggle() }
            }
            if canDeleteOriginal {
                Chip("Delete Original After", symbol: settings.trashOriginal ? "checkmark" : nil, selected: settings.trashOriginal) {
                    set { $0.trashOriginal.toggle() }
                }
            }
        }
    }

    /// Changes the settings, and keeps "Original" quality only while nothing needs a re-encode.
    private func set(_ change: (inout ConversionSettings) -> Void) {
        var s = settings
        change(&s)
        if s.codec == .copy && (s.speed != 1 || s.maxHeight > 0 || s.fps > 0) { s.codec = .h264 }
        withAnimation(.snappy(duration: 0.2)) { settings = s }
    }
}

private struct Chip: View {
    let title: String
    let symbol: String?
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, symbol: String? = nil, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.caption.weight(.bold)) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? .black : .white)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(selected ? AnyShapeStyle(Color.yellow) : AnyShapeStyle(Color.white.opacity(0.13)), in: Capsule())
            .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Player

/// The video without the system's playback controls.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
