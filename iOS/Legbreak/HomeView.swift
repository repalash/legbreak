import SwiftUI
import Photos
import UniformTypeIdentifiers
import LegbreakCore

/// Your latest recording up top, one tap from the editor; everything else in a grid below.
struct HomeView: View {
    @Environment(Library.self) private var library
    @State private var editing: Clip?
    @State private var importing = false
    @State private var importError: String?
    @State private var showExports = false
    @Environment(\.horizontalSizeClass) private var width
    /// An iPad has room for bigger pictures.
    private var wide: Bool { width == .regular }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(library.source.rawValue)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Menu {
                            @Bindable var library = library
                            Picker("Show", selection: $library.source) {
                                Label("Screen Recordings", systemImage: "record.circle").tag(Library.Source.recordings)
                                Label("All Videos", systemImage: "video").tag(Library.Source.videos)
                            }
                        } label: {
                            Label("Show", systemImage: "line.3.horizontal.decrease")
                        }
                        Button { importing = true } label: { Label("Open from Files", systemImage: "folder") }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let job = library.jobs.first {
                        ExportPill(job: job, count: library.jobs.count) { showExports = true }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(duration: 0.35), value: library.jobs.first?.id)
        }
        .fullScreenCover(item: $editing) { clip in
            EditorView(clip: clip)
        }
        .sheet(isPresented: $showExports) {
            ExportsList()
                .presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video, .quickTimeMovie, .mpeg4Movie]) { result in
            switch result {
            case .success(let url): openFile(url)
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .alert("Couldn't Open the File", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .task { openFirstForScreenshots() }
    }

    @ViewBuilder
    private var content: some View {
        switch library.authorization {
        case .notDetermined:
            Welcome(
                allow: { Task { await library.requestAccess() } },
                openFile: { importing = true })
        case .denied, .restricted:
            ContentUnavailableView {
                Label("No Access to Photos", systemImage: "photo.badge.exclamationmark")
            } description: {
                Text("Allow access in Settings to see your recordings here, or open a video from Files.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
                Button("Open from Files") { importing = true }
            }
        default:
            if library.assets.isEmpty {
                empty
            } else {
                library_
            }
        }
    }

    private var library_: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let latest = library.assets.first {
                    LatestCard(asset: latest, height: wide ? 460 : 250) { editing = Clip(asset: latest) }
                        .padding(.horizontal, 16)
                }
                if library.assets.count > 1 {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Earlier")
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 20)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 210 : 104, maximum: wide ? 300 : 180),
                                                     spacing: wide ? 16 : 10)], spacing: wide ? 16 : 10) {
                            ForEach(library.assets.dropFirst(), id: \.localIdentifier) { asset in
                                Tile(asset: asset) { editing = Clip(asset: asset) }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .refreshable { library.reload() }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(library.source == .recordings ? "No Screen Recordings" : "No Videos",
                  systemImage: library.source == .recordings ? "record.circle" : "video")
        } description: {
            if library.authorization == .limited {
                Text("Legbreak can only see the videos you chose. Choose more in Settings → Apps → Legbreak → Photos.")
            } else if library.source == .recordings {
                Text("Start a recording from Control Center. When you stop, it shows up here.")
            } else {
                Text("Videos you take show up here.")
            }
        } actions: {
            Button("Open from Files") { importing = true }
        }
    }

    private func openFile(_ url: URL) {
        // Copy it in, so it stays readable after the security scope ends
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Imports", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: copy)
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            editing = Clip(file: copy)
        } catch {
            importError = error.localizedDescription
        }
    }

    /// For screenshots: `-LegbreakOpenFirst` opens the newest video in the editor.
    private func openFirstForScreenshots() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LegbreakOpenFirst"), let first = library.assets.first {
            editing = Clip(asset: first)
        }
        #endif
    }
}

// MARK: - Welcome

private struct Welcome: View {
    var allow: () -> Void
    var openFile: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image("Glyph")
                .resizable()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .purple.opacity(0.35), radius: 18, y: 8)
            VStack(spacing: 10) {
                Text("Clip a recording in seconds")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text("Legbreak opens on your latest screen recording. Trim it, speed it up or make a GIF, and it's saved back to Photos.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            Spacer()
            VStack(spacing: 12) {
                Button(action: allow) {
                    Text("Allow Access to Photos")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                Button("Open a File Instead", action: openFile)
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Cards and tiles

/// The newest video, big, with an Edit button.
private struct LatestCard: View {
    let asset: PHAsset
    let height: CGFloat
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            PhotoImage(asset: asset, size: CGSize(width: height * 4, height: height * 4))
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Latest")
                                .font(.caption.weight(.semibold))
                                .textCase(.uppercase)
                                .foregroundStyle(.white.opacity(0.75))
                            Text(relative)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                            Text(TimeFormat.short(asset.duration))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        Spacer()
                        Label("Edit", systemImage: "scissors")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.yellow, in: Capsule())
                    }
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Edit the latest video, \(relative), \(TimeFormat.short(asset.duration))")
    }

    private var relative: String {
        guard let date = asset.creationDate else { return "Video" }
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        return date.formatted(.relative(presentation: .named)).capitalizedFirst
    }
}

private struct Tile: View {
    let asset: PHAsset
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            Color(uiColor: .secondarySystemFill)
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay { PhotoImage(asset: asset, size: CGSize(width: 640, height: 640)) }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Text(TimeFormat.short(asset.duration))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(6)
                }
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Video, \(TimeFormat.short(asset.duration)), \(asset.creationDate?.formatted() ?? "")")
    }
}

/// A Photos thumbnail that fills its frame.
struct PhotoImage: View {
    let asset: PHAsset
    let size: CGSize
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .transition(.opacity)
            } else {
                Color(uiColor: .secondarySystemFill)
            }
        }
        .task(id: asset.localIdentifier) {
            let loaded = await Self.load(asset, size: size)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }

    static func load(_ asset: PHAsset, size: CGSize) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

/// Shrinks a little while pressed.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
