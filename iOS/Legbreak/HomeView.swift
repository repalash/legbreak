import SwiftUI
import Photos
import UniformTypeIdentifiers
import LegbreakCore

struct HomeView: View {
    @Environment(Library.self) private var library
    @State private var path: [Clip] = []
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Legbreak")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { importing = true } label: { Label("Open a File", systemImage: "folder") }
                    }
                }
                .navigationDestination(for: Clip.self) { EditorView(clip: $0) }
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
        @Bindable var library = library
        switch library.authorization {
        case .notDetermined:
            ContentUnavailableView {
                Label("Your Screen Recordings", systemImage: "record.circle")
            } description: {
                Text("Legbreak shows your recent recordings so you can trim and export one in a couple of taps.")
            } actions: {
                Button("Allow Access to Photos") { Task { await library.requestAccess() } }
                    .buttonStyle(.borderedProminent)
                Button("Open a File Instead") { importing = true }
            }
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
                Button("Open a File") { importing = true }
            }
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !library.jobs.isEmpty { ExportsSection() }
                    Picker("Show", selection: $library.source) {
                        ForEach(Library.Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    grid
                }
                .padding(.vertical, 8)
            }
            .refreshable { library.reload() }
        }
    }

    @ViewBuilder
    private var grid: some View {
        if library.assets.isEmpty {
            ContentUnavailableView {
                Label(library.source == .recordings ? "No Screen Recordings" : "No Videos",
                      systemImage: library.source == .recordings ? "record.circle" : "video")
            } description: {
                Text(library.authorization == .limited
                     ? "Legbreak can only see the videos you chose. You can choose more in Settings → Apps → Legbreak → Photos."
                     : library.source == .recordings ? "Record your screen from Control Center, and it shows up here." : "Videos you take show up here.")
            }
            .padding(.top, 40)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 2)], spacing: 2) {
                ForEach(library.assets, id: \.localIdentifier) { asset in
                    NavigationLink(value: Clip(asset: asset)) {
                        AssetThumbnail(asset: asset)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            Task { await library.deleteOriginal(Clip(asset: asset)) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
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
            path.append(Clip(file: copy))
        } catch {
            importError = error.localizedDescription
        }
    }

    /// For screenshots: `-LegbreakOpenFirst` opens the newest video.
    private func openFirstForScreenshots() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LegbreakOpenFirst"), let first = library.assets.first {
            path = [Clip(asset: first)]
        }
        #endif
    }
}

/// A square thumbnail with the length, like Photos.
struct AssetThumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Color(uiColor: .secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                Text(TimeFormat.short(asset.duration))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .padding(5)
            }
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel("Video, \(TimeFormat.short(asset.duration)), \(asset.creationDate?.formatted() ?? "")")
            .task(id: asset.localIdentifier) { image = await load() }
    }

    private func load() async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        let size = CGSize(width: 300, height: 300)
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, info in
                // Opportunistic delivery can call back twice; take the final image
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded, !resumed {
                    resumed = true
                    continuation.resume(returning: image)
                }
            }
        }
    }
}
