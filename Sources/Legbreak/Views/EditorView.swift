import SwiftUI
import AVKit
import LegbreakCore
import LegbreakUI

/// The video with its trim timeline, settings in the inspector, and status with actions along the bottom.
struct EditorView: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job
    @Binding var showInspector: Bool
    var compact = false

    @State private var playback = Playback()
    @State private var selectedCut: Cut.ID?
    @State private var cropping = false
    @State private var cropAspect: CropAspect = .free
    @AppStorage("timeUnit") private var unit: TimeUnit = .time

    private var duration: Double { job.media.duration ?? 0 }
    private var clock: FrameClock { FrameClock(fps: job.media.frameRate) }
    private var pictureSize: CGSize { CGSize(width: job.media.width ?? 16, height: job.media.height ?? 9) }
    private var endValue: Double { job.trimEnd ?? duration }
    private var isTrimmed: Bool { job.trimStart > 0 || job.trimEnd != nil }

    var body: some View {
        Group {
            if compact { compactBody } else { fullBody }
        }
        .navigationTitle(job.name)
        .navigationSubtitle(infoLine)
        .focusedSceneValue(\.editor, EditorActions(
            togglePlay: playback.togglePlay,
            markIn: { startBinding.wrappedValue = playback.current },
            markOut: { endBinding.wrappedValue = playback.current },
            removePart: removePartAtPlayhead,
            restoreParts: { job.cuts = []; selectedCut = nil },
            hasRemovedParts: !job.cuts.isEmpty,
            toggleCrop: { withAnimation(.snappy(duration: 0.2)) { cropping.toggle() } },
            isCropping: cropping,
            resetTrim: { job.trimStart = 0; job.trimEnd = nil },
            isTrimmed: isTrimmed))
        .onAppear {
            playback.range = { [job] in job.trimStart...max(job.trimStart, job.trimEnd ?? job.media.duration ?? .infinity) }
            playback.cuts = { [job] in job.cuts }
            if job.inputExists { playback.load(job.input) }
            #if DEBUG
            if Snapshots.isActive {
                playback.seek(Snapshots.playhead)
                cropping = Snapshots.cropEditing && job.crop != nil
            }
            #endif
        }
        .onDisappear { playback.unload() }
    }

    // MARK: Layouts

    private var fullBody: some View {
        VStack(spacing: 0) {
            preview
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 14)
            if duration > 0 {
                transport
                    .padding(.horizontal, 20)
                    .padding(.bottom, 18)
                    .disabled(job.isActive)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ActionBar(job: job)
        }
        .inspector(isPresented: $showInspector) {
            InspectorView(job: job)
                .inspectorColumnWidth(min: 300, ideal: 340, max: 440)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showInspector.toggle() } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help(showInspector ? "Hide the settings (⌃⌘I)" : "Show the settings (⌃⌘I)")
            }
        }
    }

    /// Everything in one column: settings beside the video, trim below, the command at the bottom.
    private var compactBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 20) {
                    preview
                        .frame(maxWidth: .infinity, maxHeight: 300)
                        .layoutPriority(1)
                    CompactSettings(job: job)
                        .frame(width: 350)
                        .disabled(job.isActive)
                }
                if duration > 0 {
                    transport
                        .disabled(job.isActive)
                }
                CommandDisclosure(job: job)
                    .disabled(job.isActive)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(nsColor: .windowBackgroundColor))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ActionBar(job: job)
        }
    }

    // MARK: Preview

    private var aspect: CGFloat {
        if let w = job.media.width, let h = job.media.height, w > 0, h > 0 { return CGFloat(w) / CGFloat(h) }
        return 16 / 9
    }

    /// The picture, and while cropping its controls below it, where they can't cover the frame's handles.
    private var preview: some View {
        VStack(spacing: 12) {
            picture
            if cropping && !job.isActive { cropBar.transition(.opacity) }
        }
    }

    private var picture: some View {
        ZStack {
            if job.inputExists {
                PlayerView(player: playback.player, onKey: handleKey)
                    .overlay { snapshotPoster }
                    .overlay {
                        // Only before the first move: after that it would cover the frame being looked at
                        if !playback.isPlaying && duration > 0 && !cropping && playback.current <= job.trimStart + 0.01 {
                            Image(systemName: "play.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 64, height: 64)
                                .background(.ultraThinMaterial.opacity(0.9), in: Circle())
                                .environment(\.colorScheme, .dark)
                                .allowsHitTesting(false)
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                    .animation(.easeOut(duration: 0.15), value: playback.isPlaying)
            } else {
                Rectangle().fill(.black)
                ContentUnavailableView("Original Missing", systemImage: "questionmark.folder",
                                       description: Text("The file was moved, renamed or deleted after it was added."))
                    .environment(\.colorScheme, .dark)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .overlay {
            if job.inputExists && (cropping || job.crop != nil) {
                CropOverlay(crop: cropBinding, aspect: cropAspect.ratio, pictureSize: pictureSize,
                            editing: cropping && !job.isActive, handleSize: 14)
            }
        }
        .overlay(alignment: .topTrailing) {
            if job.inputExists && duration > 0 && !job.isActive && !cropping { cropButton.padding(10) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Crop

    private var cropBinding: Binding<CropRect> {
        Binding(get: { job.crop ?? .full }, set: { job.crop = $0.isFull ? nil : $0 })
    }

    private var cropButton: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { cropping = true }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "crop")
                Text(cropLabel)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(.black.opacity(0.45), in: Capsule())
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Crop the picture: drag the edges or corners (⌥⌘C)")
    }

    private var cropLabel: String {
        guard let crop = job.crop else { return "Crop" }
        let px = crop.pixels(width: Int(pictureSize.width), height: Int(pictureSize.height))
        return "\(px.width)×\(px.height)"
    }

    private var cropBar: some View {
        HStack(spacing: 10) {
            Picker("Aspect Ratio", selection: Binding(get: { cropAspect }, set: { aspect in
                cropAspect = aspect
                if let ratio = aspect.ratio {
                    withAnimation(.snappy(duration: 0.2)) {
                        job.crop = CropRect.centered(aspect: ratio, in: (Double(pictureSize.width), Double(pictureSize.height)))
                    }
                }
            })) {
                ForEach(CropAspect.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button("Reset") {
                withAnimation(.snappy(duration: 0.2)) { job.crop = nil; cropAspect = .free }
            }
            .disabled(job.crop == nil)
            Button("Done") { withAnimation(.snappy(duration: 0.2)) { cropping = false } }
                .buttonStyle(.borderedProminent)
                .help("Finish cropping (⌥⌘C)")
        }
    }

    @ViewBuilder
    private var snapshotPoster: some View {
        #if DEBUG
        if Snapshots.isActive { SnapshotPoster(url: job.input, time: playback.current) }
        #endif
    }

    private func handleKey(_ key: PlayerView.PlayerKey) {
        switch key {
        case .playPause: playback.togglePlay()
        case .markIn where !job.isActive: startBinding.wrappedValue = playback.current
        case .markOut where !job.isActive: endBinding.wrappedValue = playback.current
        case .removePart where !job.isActive: removePartAtPlayhead()
        case .stepBack: playback.step(-1)
        case .stepForward: playback.step(1)
        default: break
        }
    }

    // MARK: Transport

    private var transport: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button(action: playback.togglePlay) {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .help(playback.isPlaying ? "Pause (Space)" : "Play (Space)")
                .disabled(!job.inputExists)

                TrimTimeline(url: job.input, duration: duration, start: startBinding, end: endBinding,
                             cuts: $job.cuts, selectedCut: $selectedCut, current: playback.current, clock: clock,
                             onSeek: playback.seek)

                Button(action: removePartAtPlayhead) {
                    Image(systemName: "scissors")
                        .font(.system(size: 15))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                        .overlay(alignment: .topTrailing) {
                            if !job.cuts.isEmpty {
                                Text("\(job.cuts.count)")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .frame(minWidth: 14, minHeight: 14)
                                    .background(Color.red, in: Capsule())
                                    .offset(x: 3, y: -2)
                            }
                        }
                }
                .buttonStyle(.borderless)
                .help("Remove a part around the playhead (X). Drag its red edges to adjust it; click × to bring it back.")
            }

            HStack(spacing: 6) {
                Button { playback.step(-1) } label: { Image(systemName: "backward.frame") }
                    .buttonStyle(.borderless)
                    .help("Previous frame (←)")
                Button { playback.step(1) } label: { Image(systemName: "forward.frame") }
                    .buttonStyle(.borderless)
                    .help("Next frame (→)")

                Group {
                    Text(clock.format(playback.current, unit))
                        .foregroundStyle(.primary)
                    + Text(" / " + clock.format(duration, unit))
                        .foregroundStyle(.secondary)
                    + Text(unit == .frames ? "" : "   frame \(clock.frame(at: playback.current))")
                        .foregroundStyle(.tertiary)
                }
                .lineLimit(1)
                .textSelection(.enabled)
                .help("\(TimeFormat.precise(playback.current)) · frame \(clock.frame(at: playback.current)) · \(clock.timecode(playback.current)) at \(FFmpegCommand.num(clock.fps)) fps")

                Spacer(minLength: 12)

                Picker("Units", selection: $unit) {
                    ForEach(TimeUnit.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .help("Show and type times as a time, a frame number or a timecode")

                trimField("Start", value: startBinding, systemImage: "arrow.right.to.line",
                          help: "Start at the playhead (⌘[ or I)")
                Text("–").foregroundStyle(.tertiary)
                trimField("End", value: endBinding, systemImage: "arrow.left.to.line",
                          help: "End at the playhead (⌘] or O)")

                Button { job.trimStart = 0; job.trimEnd = nil } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help("Reset trim")
                .opacity(isTrimmed ? 1 : 0)
                .disabled(!isTrimmed)
            }
            .font(.callout.monospacedDigit())
            .padding(.leading, 38)
        }
    }

    /// Marks a part around the playhead for removal; its edges can then be dragged.
    private func removePartAtPlayhead() {
        let t = min(max(playback.current, job.trimStart), endValue)
        if let existing = Timeline.cut(at: t, in: job.cuts) {
            selectedCut = existing.id
            return
        }
        let half = max(0.25, min(1, (endValue - job.trimStart) * 0.05))
        var start = max(job.trimStart, t - half), end = min(endValue, t + half)
        if let before = job.cuts.filter({ $0.end <= t }).map(\.end).max() { start = max(start, before) }
        if let after = job.cuts.filter({ $0.start >= t }).map(\.start).min() { end = min(end, after) }
        guard end - start >= 0.1 else { return }
        let cut = Cut(start: start, end: end)
        job.cuts.append(cut)
        selectedCut = cut.id
    }

    private func trimField(_ title: String, value: Binding<Double>, systemImage: String, help: String) -> some View {
        HStack(spacing: 2) {
            TimeField(title: title, value: value, clock: clock, unit: unit)
            Button { value.wrappedValue = playback.current } label: { Image(systemName: systemImage) }
                .buttonStyle(.borderless)
                .help(help)
        }
    }

    // MARK: Trim bindings

    private var startBinding: Binding<Double> {
        Binding(get: { job.trimStart },
                set: { job.trimStart = max(0, min($0, endValue - 0.1)) })
    }

    private var endBinding: Binding<Double> {
        Binding(get: { endValue },
                set: { v in
                    let v = max(job.trimStart + 0.1, v)
                    if duration > 0 { job.trimEnd = v >= duration - 0.05 ? nil : min(v, duration) } else { job.trimEnd = v }
                })
    }

    private var infoLine: String {
        var parts: [String] = []
        if let w = job.media.width, let h = job.media.height { parts.append("\(w)×\(h)") }
        if let f = job.media.frameRate { parts.append("\(Int(f.rounded())) fps") }
        if duration > 0 { parts.append(TimeFormat.short(duration)) }
        if job.inputSize > 0 { parts.append(sizeText(job.inputSize)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Bottom bar

struct ActionBar: View {
    @Environment(AppStore.self) private var store
    let job: Job
    @State private var showDetails = false

    var body: some View {
        HStack(spacing: 12) {
            status
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Status

    @ViewBuilder
    private var status: some View {
        switch job.status {
        case .ready where !job.inputExists:
            statusLabel("questionmark.folder", .secondary,
                        title: "Original missing",
                        detail: job.message ?? "It was moved or deleted after it was added.")
        case .ready, .cancelled:
            let spec = job.spec
            statusLabel(job.status == .cancelled ? "xmark.circle" : "arrow.down.doc", .secondary,
                        title: spec.output.lastPathComponent,
                        detail: readyDetail(spec))
        case .queued:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Waiting for the video ahead of it…").foregroundStyle(.secondary)
            }
        case .running:
            HStack(spacing: 12) {
                ProgressView(value: job.progress)
                    .frame(maxWidth: 260)
                Text("\(Int(job.progress * 100))%" + (job.timeRemaining.map { " · " + Format.remaining($0) } ?? ""))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .done:
            statusLabel("checkmark.circle.fill", .green,
                        title: "\(sizeText(job.inputSize)) → \(sizeText(job.outputSize))"
                            + (job.sizeChange.map { "  ·  \($0)" } ?? ""),
                        detail: job.message ?? job.output?.lastPathComponent ?? "")
        case .failed:
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                Text(job.message ?? "Failed")
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(job.message ?? "")
                if job.details != nil {
                    Button("Details") { showDetails.toggle() }
                        .buttonStyle(.link)
                        .popover(isPresented: $showDetails, arrowEdge: .top) { detailsPopover }
                }
            }
        }
    }

    private func statusLabel(_ symbol: String, _ color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private func readyDetail(_ spec: JobSpec) -> String {
        var parts: [String] = []
        let folder = spec.output.deletingLastPathComponent()
        parts.append("in " + FileManager.default.displayName(atPath: folder.path))
        if let d = FFmpegCommand.expectedDuration(spec) { parts.append(TimeFormat.short(d) + " long") }
        if spec.settings.format != .gif { parts.append(spec.settings.codec.label) }
        if job.status == .cancelled { parts.insert("Cancelled", at: 0) }
        return parts.joined(separator: " · ")
    }

    private var detailsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FFmpeg said:").font(.headline)
            ScrollView {
                Text(job.details ?? "")
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 140)
            HStack {
                if job.needsAccess {
                    Button("Open Privacy Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                    }
                }
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.details ?? "", forType: .string)
                }
            }
            .controlSize(.regular)
        }
        .padding(14)
        .frame(width: 480)
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        if job.isActive {
            Button("Cancel") { store.cancel(job) }
        } else {
            moreMenu
            if job.status == .done, let out = job.output {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([out]) }
                Button("Open") { NSWorkspace.shared.open(out) }
                    .buttonStyle(.borderedProminent)
            } else {
                if job.status == .failed && job.needsAccess {
                    Button("Privacy Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                    }
                }
                if job.inputExists {
                    Button(role: .destructive) { store.requestTrash(job) } label: {
                        Label("Trash Original", systemImage: "trash")
                    }
                    .help("Move the original to the Trash without converting it (⌘⌫)")
                }
                Button(job.status == .failed ? "Try Again" : "Convert") { store.enqueue(job) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!job.canConvert)
                    .help("Convert this video (⌘↩)")
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            if job.status == .done {
                Button("Convert Again") { store.enqueue(job) }
                    .disabled(!job.canConvert)
                Divider()
            }
            Button("Apply Settings to All Waiting") {
                store.apply(job.settings, presetID: job.presetID, toReadyExcept: job)
            }
            .disabled(!store.jobs.contains { $0.status == .ready && $0.id != job.id })
            if job.inputExists {
                Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.input]) }
                Divider()
                Button("Move Original to Trash…", role: .destructive) { store.requestTrash(job) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More actions")
    }
}

/// Text field for times like 1:05.5 that only commits valid values.
struct TimeField: View {
    let title: String
    @Binding var value: Double
    var clock = FrameClock(fps: 30)
    var unit: TimeUnit = .time
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(clock.format(0, unit)))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: unit == .frames ? 64 : 96)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onChange(of: value) { _, v in if !focused { text = clock.format(v, unit) } }
            .onChange(of: unit) { _, u in text = clock.format(value, u) }
            .onAppear { text = clock.format(value, unit) }
            .accessibilityLabel(title)
            .help("\(title): type a \(unit == .time ? "time like 1:05.5" : unit == .frames ? "frame number" : "timecode like 00:00:05:13")")
    }

    private func commit() {
        if let v = clock.parse(text, unit) { value = v }
        text = clock.format(value, unit)
    }
}
