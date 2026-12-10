import SwiftUI
import AVFoundation
import LegbreakCore

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("compactLayout") private var compact = false
    @AppStorage("skipTrashConfirmation") private var skipTrashConfirmation = false
    @State private var dropTargeted = false

    var body: some View {
        @Bindable var store = store
        Group {
            if compact { compactLayout } else { fullLayout }
        }
        .frame(minWidth: compact ? 760 : 900, minHeight: compact ? 520 : 560)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { compact.toggle() } label: {
                    Label(compact ? "Full Layout" : "Compact Layout",
                          systemImage: compact ? "rectangle.split.3x1" : "rectangle.compress.vertical")
                }
                .help(compact ? "Switch to the full layout with sidebar and inspector (⌘2)"
                              : "Switch to the compact layout (⌘1)")
            }
        }
        .onChange(of: compact) { _, isCompact in WindowSizer.resize(compact: isCompact) }
        .dropDestination(for: URL.self) { urls, _ in
            store.add(urls)
            return !urls.isEmpty
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.15)) { dropTargeted = targeted }
        }
        .overlay {
            if dropTargeted { DropHighlight() }
        }
        .confirmationDialog(trashTitle, isPresented: Binding(get: { store.pendingTrash != nil },
                                                             set: { if !$0 { store.pendingTrash = nil } }),
                            titleVisibility: .visible, presenting: store.pendingTrash) { job in
            Button("Move to Trash", role: .destructive) { store.confirmTrash(job) }
            Button("Cancel", role: .cancel) {}
        } message: { job in
            Text(job.status == .done
                 ? "The converted copy is kept. You can put the original back from the Trash."
                 : "It hasn't been converted, and it leaves the list. You can put it back from the Trash.")
        }
        .dialogSuppressionToggle("Don't ask again", isSuppressed: $skipTrashConfirmation)
    }

    private var trashTitle: String {
        "Move “\(store.pendingTrash?.name ?? "")” to the Trash?"
    }

    private var fullLayout: some View {
        NavigationSplitView {
            QueueSidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 380)
        } detail: {
            if let job = store.selectedJob {
                EditorView(job: job, showInspector: $showInspector)
                    .id(job.id)
            } else {
                EmptyDetail()
                    .navigationTitle("Legbreak")
                    .navigationSubtitle(store.jobs.isEmpty ? "" : "\(store.jobs.count) video\(store.jobs.count == 1 ? "" : "s")")
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { store.enqueueAllReady() } label: {
                    Label("Convert All", systemImage: "play.square.stack")
                }
                .help("Convert every video that's waiting (⇧⌘↩)")
                .disabled(store.readyCount == 0)
            }
        }
    }

    private var compactLayout: some View {
        VStack(spacing: 0) {
            if !store.jobs.isEmpty { QueueStrip() }
            if let job = store.selectedJob {
                EditorView(job: job, showInspector: $showInspector, compact: true)
                    .id(job.id)
            } else {
                EmptyDetail()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle("Legbreak")
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { store.openPanel() } label: { Label("Add Videos", systemImage: "plus") }
                    .help("Add videos (⌘O)")
            }
        }
    }
}

/// Gives the window a size that suits the layout when switching.
enum WindowSizer {
    @MainActor
    static func resize(compact: Bool) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        let size = compact ? NSSize(width: 880, height: 820) : NSSize(width: 1240, height: 800)
        var frame = window.frame
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        if let screen = window.screen?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, screen.minX), screen.maxX - size.width)
            frame.origin.y = max(frame.origin.y, screen.minY)
        }
        window.setFrame(frame, display: true, animate: true)
    }
}

// MARK: - Sidebar

struct QueueSidebar: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selection) {
            if !store.jobs.isEmpty {
                Section("Videos") {
                    ForEach(store.jobs) { job in
                        JobRow(job: job)
                            .tag(job.id)
                            .contextMenu { JobMenu(job: job) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if let job = store.selectedJob { store.remove(job) }
        }
        .overlay {
            if store.jobs.isEmpty {
                Text("No Videos")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.jobs.isEmpty { footer }
        }
        .toolbar {
            ToolbarItem {
                Button { store.openPanel() } label: { Label("Add Videos", systemImage: "plus") }
                    .help("Add videos (⌘O)")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if store.hasFinished {
                Button("Clear Finished") { store.clearFinished() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("Remove finished videos from the list (⌥⌘K)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var summary: String {
        let active = store.activeCount, ready = store.readyCount
        if active > 0 { return "Converting \(active) of \(active + ready)" }
        if ready > 0 { return "\(ready) waiting" }
        return "\(store.jobs.count) video\(store.jobs.count == 1 ? "" : "s")"
    }

}

struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(spacing: 10) {
            Thumbnail(url: job.input, size: CGSize(width: 54, height: 34))
                .overlay(alignment: .bottomTrailing) {
                    if let d = job.media.duration {
                        Text(TimeFormat.short(d))
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                            .padding(2)
                    }
                }
                .opacity(job.inputExists || job.status == .done ? 1 : 0.5)

            VStack(alignment: .leading, spacing: 2) {
                Text(job.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(job.status == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .monospacedDigit()
            }

            Spacer(minLength: 0)
            accessory
                .frame(width: 18)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch job.status {
        case .ready:
            if !job.inputExists { return "Original is missing" }
            return job.settings.format.label + (job.settings.speed != 1 ? " · \(FFmpegCommand.num(job.settings.speed))×" : "")
        case .queued: return "Waiting"
        case .running:
            if let left = job.timeRemaining { return "\(Int(job.progress * 100))% · \(Format.remaining(left))" }
            return "Converting… \(Int(job.progress * 100))%"
        case .done: return "\(sizeText(job.inputSize)) → \(sizeText(job.outputSize))"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }

    @ViewBuilder
    private var accessory: some View {
        switch job.status {
        case .running:
            ProgressRing(progress: job.progress)
        case .queued:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .ready where !job.inputExists:
            Image(systemName: "questionmark.folder").foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }
}

/// The first frame of a video, clipped to a fixed size. Cached, so the list scrolls smoothly.
struct Thumbnail: View {
    let url: URL
    var size: CGSize
    @State private var image: CGImage?

    private static let cache = NSCache<NSURL, CGImageBox>()
    final class CGImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

    var body: some View {
        ZStack {
            Rectangle().fill(Color(nsColor: .quaternaryLabelColor))
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
            } else {
                Image(systemName: "film")
                    .font(.system(size: size.height * 0.4))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
        .task(id: url) { image = await Self.make(url) }
    }

    static func make(_ url: URL) async -> CGImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit.image }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        guard let result = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) else { return nil }
        cache.setObject(CGImageBox(result.image), forKey: url as NSURL)
        return result.image
    }
}

/// A small determinate progress ring.
struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
        }
        .frame(width: 15, height: 15)
        .accessibilityLabel("\(Int(progress * 100)) percent")
    }
}

// MARK: - Empty state and drop target

struct EmptyDetail: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ContentUnavailableView {
            Label("Drop Videos Here", systemImage: "film.stack")
        } description: {
            Text("Trim, speed up, shrink or convert to MP4, MOV and GIF.\nOr right-click a video in Finder and choose Open With → Legbreak.")
        } actions: {
            Button("Add Videos…") { store.openPanel() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

struct DropHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.accentColor.opacity(0.08))
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
            .overlay {
                Label("Drop to Add", systemImage: "plus.circle.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
            }
            .padding(8)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

// MARK: - Formatting

enum Format {
    static func remaining(_ seconds: TimeInterval) -> String {
        if seconds < 5 { return "almost done" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .short
        f.maximumUnitCount = 1
        f.allowedUnits = seconds < 60 ? [.second] : [.minute, .hour]
        return (f.string(from: seconds.rounded()) ?? "") + " left"
    }
}
