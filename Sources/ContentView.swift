import SwiftUI
import AVFoundation

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @State private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            QueueList()
                .navigationSplitViewColumnWidth(min: 240, ideal: 270, max: 400)
        } detail: {
            if let job = store.selectedJob {
                EditorView(job: job).id(job.id)
            } else {
                ContentUnavailableView {
                    Label("Drop videos here", systemImage: "film.stack")
                } description: {
                    Text("Or right-click a video in Finder and choose Open With → QuickClip.")
                } actions: {
                    Button("Open…") { store.openPanel() }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { store.openPanel() } label: { Label("Add Videos", systemImage: "plus") }
                    .help("Add videos (⌘O)")
                Button { store.enqueueAllReady() } label: { Label("Convert All", systemImage: "play.fill") }
                    .help("Convert every video that's waiting")
                    .disabled(store.readyCount == 0)
                Button { store.clearFinished() } label: { Label("Clear Finished", systemImage: "checklist.checked") }
                    .help("Remove finished items from the list")
                    .disabled(!store.hasFinished)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.add(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct QueueList: View {
    @Environment(AppStore.self) private var store
    @State private var pendingTrash: Job?

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selection) {
            ForEach(store.jobs) { job in
                JobRow(job: job)
                    .tag(job.id)
                    .contextMenu { menu(for: job) }
            }
        }
        .onDeleteCommand {
            if let job = store.selectedJob { store.remove(job) }
        }
        .overlay {
            if store.jobs.isEmpty {
                Text("No videos yet").foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Move “\(pendingTrash?.name ?? "")” to the Trash?",
                            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }),
                            titleVisibility: .visible, presenting: pendingTrash) { job in
            Button("Move to Trash", role: .destructive) { store.trashOriginal(job) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can put it back from the Trash.")
        }
    }

    @ViewBuilder
    private func menu(for job: Job) -> some View {
        if job.isActive {
            Button("Cancel") { store.cancel(job) }
        } else if job.inputExists {
            Button(job.status == .done ? "Convert Again" : "Convert") { store.enqueue(job) }
        }
        if let out = job.output {
            Button("Show Result in Finder") { NSWorkspace.shared.activateFileViewerSelecting([out]) }
            Button("Open Result") { NSWorkspace.shared.open(out) }
        }
        if job.inputExists {
            Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.input]) }
            if !job.isActive {
                Button("Move Original to Trash…") { pendingTrash = job }
            }
        }
        Divider()
        Button("Remove from List") { store.remove(job) }
    }
}

struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(spacing: 10) {
            Thumbnail(url: job.input, width: 64, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if job.status == .running {
                    ProgressView(value: job.progress)
                        .controlSize(.small)
                } else {
                    Label(statusText, systemImage: statusIcon)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var statusText: String {
        switch job.status {
        case .ready:
            if !job.inputExists { return "Original is gone" }
            if let d = job.media.duration { return "Ready · \(TimeFormat.string(d))" }
            return "Ready"
        case .queued: return "Waiting…"
        case .running: return "\(Int(job.progress * 100))%"
        case .done: return "\(sizeText(job.inputSize)) → \(sizeText(job.outputSize))"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }

    private var statusIcon: String {
        switch job.status {
        case .ready: return job.inputExists ? "circle" : "questionmark.folder"
        case .queued: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private var statusColor: Color {
        switch job.status {
        case .done: return .green
        case .failed: return .red
        default: return .secondary
        }
    }
}

/// A fixed-size, clipped first frame of the video.
struct Thumbnail: View {
    let url: URL
    var width: CGFloat = 64
    var height: CGFloat = 40
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
            } else {
                Image(systemName: "film").foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: url) { image = await Self.make(url) }
    }

    static func make(_ url: URL) async -> NSImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        guard let result = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) else { return nil }
        return NSImage(cgImage: result.image, size: .zero)
    }
}
