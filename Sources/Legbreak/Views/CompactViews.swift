import SwiftUI
import LegbreakCore

/// The settings people change most, next to the video in the compact layout.
struct CompactSettings: View {
    @Bindable var job: Job
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    label("Preset")
                    HStack(spacing: 4) {
                        PresetPicker(job: job).labelsHidden()
                        PresetMenu(job: job)
                    }
                }
                GridRow {
                    label("Format")
                    Picker("Format", selection: $job.settings.format) {
                        ForEach(OutputFormat.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    label("Speed")
                    SpeedControl(job: job)
                }
                GridRow {
                    label("Save to")
                    FolderPicker(job: job).labelsHidden()
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Remove audio", isOn: $job.settings.removeAudio)
                            .disabled(job.settings.format == .gif)
                        Toggle("Remove metadata", isOn: $job.settings.stripMetadata)
                        Toggle("Move original to Trash when done", isOn: $job.settings.trashOriginal)
                    }
                    .toggleStyle(.checkbox)
                }
            }

            HStack {
                PresetEditedRow(job: job)
                Spacer(minLength: 0)
                Button {
                    showAll.toggle()
                } label: {
                    Label("All Settings", systemImage: "slider.horizontal.3")
                }
                .controlSize(.small)
                .help("Encoder, quality, resolution, frame rate, file name and more")
                .popover(isPresented: $showAll, arrowEdge: .bottom) {
                    InspectorView(job: job)
                        .frame(width: 360, height: 560)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: job.input.path))
                .resizable()
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(info)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    private var info: String {
        var parts: [String] = []
        if let w = job.media.width, let h = job.media.height { parts.append("\(w)×\(h)") }
        if let f = job.media.frameRate { parts.append("\(Int(f.rounded())) fps") }
        if let d = job.media.duration { parts.append(TimeFormat.short(d)) }
        if job.inputSize > 0 { parts.append(sizeText(job.inputSize)) }
        return parts.joined(separator: " · ")
    }
}

/// The FFmpeg command under a disclosure triangle.
struct CommandDisclosure: View {
    @Bindable var job: Job
    @AppStorage("showCommand") private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            CommandEditor(job: job)
                .padding(.top, 6)
        } label: {
            HStack(spacing: 6) {
                Label("FFmpeg Command", systemImage: "terminal")
                    .font(.headline)
                if job.customCommand != nil {
                    Text("Edited")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.15), in: Capsule())
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { expanded.toggle() } }
        }
    }
}

// MARK: - Queue strip

/// Every video in the queue as a row of chips along the top of the compact layout.
struct QueueStrip: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Queue")
                    .font(.subheadline.weight(.semibold))
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                if store.readyCount > 1 {
                    Button("Convert All") { store.enqueueAllReady() }
                        .help("Convert every video that's waiting (⇧⌘↩)")
                }
                if store.hasFinished {
                    Button("Clear Finished") { store.clearFinished() }
                        .help("Remove finished videos from the queue (⌥⌘K)")
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.jobs) { job in
                            QueueChip(job: job, selected: store.selection == job.id)
                                .id(job.id)
                                .onTapGesture { store.selection = job.id }
                                .contextMenu { JobMenu(job: job) }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onChange(of: store.selection) { _, id in
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var summary: String {
        let active = store.activeCount, ready = store.readyCount, done = store.jobs.filter { $0.status == .done }.count
        var parts: [String] = []
        if let running = store.jobs.first(where: { $0.status == .running }) {
            var text = "converting \(active == 1 ? "1" : "1 of \(active)")"
            if let left = running.timeRemaining { text += ", " + Format.remaining(left) }
            parts.append(text)
        } else if active > 0 {
            parts.append("\(active) queued")
        }
        if ready > 0 { parts.append("\(ready) waiting") }
        if done > 0 { parts.append("\(done) done") }
        return parts.joined(separator: " · ")
    }
}

struct QueueChip: View {
    let job: Job
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Thumbnail(url: job.input, size: CGSize(width: 44, height: 28))
            VStack(alignment: .leading, spacing: 2) {
                Text(job.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                status
            }
            .frame(width: 130, alignment: .leading)
        }
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.quinary),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
        .overlay(alignment: .bottom) {
            if job.status == .running {
                GeometryReader { geo in
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(4, geo.size.width * job.progress), height: 3)
                }
                .frame(height: 3)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .help(job.name)
    }

    @ViewBuilder
    private var status: some View {
        let (text, symbol, color): (String, String?, Color) = {
            switch job.status {
            case .ready: return (job.inputExists ? "Waiting" : "Original missing", nil, .secondary)
            case .queued: return ("Queued", "clock", .secondary)
            case .running:
                return ("\(Int(job.progress * 100))%" + (job.timeRemaining.map { " · " + Format.remaining($0) } ?? ""),
                        nil, .secondary)
            case .done: return (job.sizeChange ?? "Done", "checkmark.circle.fill", .green)
            case .failed: return ("Failed", "exclamationmark.triangle.fill", .red)
            case .cancelled: return ("Cancelled", "xmark.circle", .secondary)
            }
        }()
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).foregroundStyle(color) }
            Text(text).foregroundStyle(job.status == .failed ? .red : .secondary)
        }
        .font(.caption)
        .lineLimit(1)
    }
}
