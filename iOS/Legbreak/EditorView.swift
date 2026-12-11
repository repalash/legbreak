import SwiftUI
import AVKit
import LegbreakCore
import LegbreakEngine

/// Trim, pick a few settings, export. The settings are remembered for the next video.
struct EditorView: View {
    let clip: Clip
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var asset: AVAsset?
    @State private var loadError: String?
    @State private var player = AVPlayer()
    @State private var duration: Double = 0
    @State private var aspect: CGFloat = 16 / 9
    @State private var current: Double = 0
    @State private var trimStart: Double = 0
    @State private var trimEnd: Double = 0
    @State private var settings = ConversionSettings()
    @State private var confirmDelete = false
    @State private var job: ExportJob?
    @State private var observer: Any?

    var body: some View {
        VStack(spacing: 0) {
            preview
            if let asset, duration > 0 {
                trim(asset)
            }
            SettingsForm(settings: $settings, canDeleteOriginal: clip.asset != nil)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { exportBar }
        .navigationTitle(clip.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if clip.asset != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Delete Original", systemImage: "trash")
                    }
                }
            }
        }
        .confirmationDialog("Delete this recording without exporting it?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Recording", role: .destructive) {
                Task { if await library.deleteOriginal(clip) { dismiss() } }
            }
        } message: {
            Text("It goes to Recently Deleted in Photos, where you can get it back for 30 days.")
        }
        .sheet(item: $job) { job in
            ExportSheet(job: job) { dismiss() }
                .presentationDetents([.height(380)])
                .interactiveDismissDisabled(job.isRunning)
        }
        .task { await load() }
        .onAppear { settings = library.settings }
        .onDisappear {
            player.pause()
            if let observer { player.removeTimeObserver(observer) }
            observer = nil
        }
        .onChange(of: settings) { _, new in library.settings = new }
    }

    // MARK: Preview and trim

    private var preview: some View {
        ZStack {
            Color.black
            if asset != nil {
                VideoPlayer(player: player)
                    .aspectRatio(aspect, contentMode: .fit)
            } else if let loadError {
                ContentUnavailableView("Couldn't Open the Video", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
                    .environment(\.colorScheme, .dark)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 280)
    }

    private func trim(_ asset: AVAsset) -> some View {
        VStack(spacing: 8) {
            TrimTimeline(asset: asset, duration: duration, start: $trimStart, end: $trimEnd, current: current) { t in
                player.pause()
                current = t
                player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            HStack {
                Text(TimeFormat.string(trimStart))
                Spacer()
                Text(summary)
                    .foregroundStyle(.primary)
                Spacer()
                Text(TimeFormat.string(trimEnd))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var summary: String {
        let kept = max(0, trimEnd - trimStart)
        let out = VideoExporter.isPassthrough(settings) ? kept : kept / max(0.1, settings.speed)
        if abs(out - kept) > 0.05 { return "\(TimeFormat.short(kept)) → \(TimeFormat.short(out))" }
        return TimeFormat.string(kept) + " long"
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
                    current = time.seconds
                    // Play only the kept part
                    if player.rate > 0, current >= trimEnd - 0.02 {
                        player.pause()
                        player.seek(to: CMTime(seconds: trimStart, preferredTimescale: 600))
                    }
                }
            }
            #if DEBUG
            // For testing: `-LegbreakAutoExport` trims a little and exports straight away
            if ProcessInfo.processInfo.arguments.contains("-LegbreakAutoExport") {
                trimStart = min(1, length / 4)
                trimEnd = max(trimStart + 0.5, length - 1)
                job = library.export(clip, asset: loaded, settings: settings, trimStart: trimStart, trimEnd: trimEnd)
            }
            #endif
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Export

    private var exportBar: some View {
        VStack(spacing: 6) {
            Button {
                guard let asset else { return }
                player.pause()
                job = library.export(clip, asset: asset, settings: settings,
                                     trimStart: trimStart, trimEnd: trimEnd >= duration - 0.01 ? nil : trimEnd)
            } label: {
                Label(exportTitle, systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(asset == nil || trimEnd - trimStart < 0.1)

            Text(destination)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
    }

    private var exportTitle: String {
        settings.format == .gif ? "Export GIF" : "Export \(settings.format.label)"
    }

    private var destination: String {
        var parts: [String] = [library.saveToPhotos ? "Saves to Photos" : "Ready to share"]
        if settings.trashOriginal && clip.asset != nil { parts.append("deletes the original") }
        return parts.joined(separator: ", then ")
    }
}

/// The settings, with quick presets on top.
struct SettingsForm: View {
    @Binding var settings: ConversionSettings
    let canDeleteOriginal: Bool
    @Environment(Library.self) private var library

    private struct Quick: Identifiable {
        let id: String
        let symbol: String
        let apply: (inout ConversionSettings) -> Void
    }

    private let quick: [Quick] = [
        Quick(id: "Original", symbol: "film") { $0.format = .mp4; $0.codec = .copy; $0.speed = 1; $0.maxHeight = 0; $0.fps = 0 },
        Quick(id: "Small", symbol: "arrow.down.right.and.arrow.up.left") {
            $0.format = .mp4; $0.codec = .hevc; $0.maxHeight = 1080; $0.fps = 30; $0.speed = 1
        },
        Quick(id: "2× Fast", symbol: "hare") { $0.format = .mp4; $0.codec = .h264; $0.speed = 2; $0.removeAudio = true },
        Quick(id: "GIF", symbol: "photo.stack") { $0.format = .gif; $0.maxHeight = 480; $0.fps = 15 },
    ]

    var body: some View {
        @Bindable var library = library
        Form {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quick) { q in
                            Button { withAnimation { q.apply(&settings) } } label: {
                                Label(q.id, systemImage: q.symbol)
                                    .font(.subheadline.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }

            Section("Edit") {
                Picker("Speed", selection: $settings.speed) {
                    ForEach([1.0, 1.5, 2, 4], id: \.self) { Text(FFmpegCommand.num($0) + "×").tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                Toggle("Remove Audio", isOn: $settings.removeAudio)
                    .disabled(settings.format == .gif)
            }

            Section {
                Picker("Format", selection: $settings.format) {
                    ForEach(OutputFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                if settings.format != .gif {
                    Picker("Quality", selection: codec) {
                        Text("Original (fastest)").tag(VideoCodec.copy)
                        Text("H.264 (works everywhere)").tag(VideoCodec.h264)
                        Text("HEVC (smaller)").tag(VideoCodec.hevc)
                    }
                }
                if !VideoExporter.isPassthrough(settings) || settings.codec != .copy {
                    Picker("Resolution", selection: $settings.maxHeight) {
                        Text("Original").tag(0)
                        ForEach(settings.format == .gif ? [720, 480, 360, 240] : [2160, 1080, 720, 540], id: \.self) {
                            Text("Up to \($0)p").tag($0)
                        }
                    }
                    Picker("Frame Rate", selection: $settings.fps) {
                        Text(settings.format == .gif ? "15 fps" : "Original").tag(0)
                        ForEach(settings.format == .gif ? [30, 24, 10] : [60, 30, 24], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                }
            } header: {
                Text("Output")
            } footer: {
                if settings.codec == .copy && settings.format != .gif {
                    Text(VideoExporter.isPassthrough(settings)
                         ? "Copies the video as it is: fastest, no quality loss."
                         : "Speed, resolution and frame rate changes need a re-encode, so this uses H.264.")
                }
            }

            Section("After Export") {
                Toggle("Save to Photos", isOn: $library.saveToPhotos)
                Toggle("Remove Metadata", isOn: $settings.stripMetadata)
                if canDeleteOriginal {
                    Toggle(isOn: $settings.trashOriginal) {
                        Text("Delete Original")
                        Text("Moves the recording to Recently Deleted once the new one is saved.")
                    }
                }
            }
        }
        .onChange(of: settings.speed) { _, _ in fixCopyMode() }
        .onChange(of: settings.maxHeight) { _, _ in fixCopyMode() }
        .onChange(of: settings.fps) { _, _ in fixCopyMode() }
    }

    /// iOS only offers hardware H.264 and HEVC, so the Mac's software and hardware choices fold together.
    private var codec: Binding<VideoCodec> {
        Binding(get: {
            switch settings.codec {
            case .hevc, .hevcHardware: return .hevc
            case .copy: return .copy
            default: return .h264
            }
        }, set: { settings.codec = $0 })
    }

    /// "Original" can't change speed, size or frame rate, so switch to H.264 when one of those is changed.
    private func fixCopyMode() {
        if settings.codec == .copy && (settings.speed != 1 || settings.maxHeight > 0 || settings.fps > 0) {
            settings.codec = .h264
        }
    }
}
