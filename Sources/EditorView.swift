import SwiftUI
import AVKit

/// Preview and trim on the left, every setting in a compact panel on the right, actions along the bottom.
struct EditorView: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job

    @State private var player = AVPlayer()
    @State private var timeObserver: Any?
    @State private var current: Double = 0
    @State private var namingPreset = false
    @State private var newPresetName = ""
    @State private var confirmTrash = false
    @State private var showDetails = false
    @State private var showCommand = false

    private var duration: Double { job.media.duration ?? 0 }
    private var endValue: Double { job.trimEnd ?? duration }
    private var gif: Bool { job.settings.format == .gif }
    private var copy: Bool { FFmpegCommand.isCopy(job.settings) }
    private var spec: JobSpec { job.spec }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                previewColumn
                    .padding(20)
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                ScrollView {
                    settingsColumn.padding(16)
                }
                .frame(width: 350)
                .disabled(job.isActive)
            }
            Divider()
            bottomBar
        }
        .onAppear(perform: setUpPlayer)
        .onDisappear(perform: tearDownPlayer)
        .sheet(isPresented: $namingPreset) { presetNameSheet }
        .confirmationDialog("Move “\(job.name)” to the Trash?", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { store.trashOriginal(job) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(job.status == .done
                 ? "The converted copy is kept. You can put the original back from the Trash."
                 : "It hasn't been converted yet. You can put it back from the Trash.")
        }
    }

    // MARK: Left: preview and trim

    private var aspect: CGFloat {
        if let w = job.media.width, let h = job.media.height, w > 0, h > 0 { return CGFloat(w) / CGFloat(h) }
        return 16 / 9
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Rectangle().fill(.black)
                if job.inputExists {
                    VideoPlayer(player: player)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "questionmark.folder").font(.system(size: 34))
                        Text("The original file is no longer here")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .aspectRatio(aspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(alignment: .firstTextBaseline) {
                Text(job.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                Text(infoLine).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }

            if duration > 0 { trimControls }
        }
    }

    private var trimControls: some View {
        VStack(spacing: 6) {
            TrimBar(duration: duration, start: startBinding, end: endBinding, current: current, onSeek: seek)
            HStack {
                Text(TimeFormat.string(current)).monospacedDigit()
                Spacer()
                Text(selectionSummary)
                Spacer()
                Text(TimeFormat.string(duration)).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text("Start").foregroundStyle(.secondary)
                TimeField(value: startBinding)
                Button { startBinding.wrappedValue = current } label: { Image(systemName: "arrow.right.to.line") }
                    .help("Start at the playhead")
                Spacer()
                if job.trimStart > 0 || job.trimEnd != nil {
                    Button("Reset Trim") { job.trimStart = 0; job.trimEnd = nil }
                }
                Spacer()
                Text("End").foregroundStyle(.secondary)
                TimeField(value: endBinding)
                Button { endBinding.wrappedValue = current } label: { Image(systemName: "arrow.left.to.line") }
                    .help("End at the playhead")
            }
            .padding(.top, 4)
        }
        .disabled(job.isActive)
    }

    private var infoLine: String {
        var parts: [String] = []
        if let w = job.media.width, let h = job.media.height { parts.append("\(w)×\(h)") }
        if let f = job.media.frameRate { parts.append("\(Int(f.rounded())) fps") }
        if duration > 0 { parts.append(TimeFormat.string(duration)) }
        if job.inputSize > 0 { parts.append(sizeText(job.inputSize)) }
        return parts.joined(separator: " · ")
    }

    private var selectionSummary: String {
        let length = max(0, endValue - job.trimStart)
        let out = copy ? length : length / max(0.1, job.settings.speed)
        var text = "Using \(TimeFormat.string(length))"
        if abs(out - length) > 0.05 { text += " → \(TimeFormat.string(out)) after speed change" }
        return text
    }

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

    private func setUpPlayer() {
        guard job.inputExists else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: job.input))
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
                                                      queue: .main) { time in
            let t = time.seconds
            guard t.isFinite else { return }
            current = t
            // Stop at the end of the trimmed part while playing
            if player.rate > 0, job.trimEnd != nil, t >= endValue { player.pause() }
        }
    }

    private func tearDownPlayer() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func seek(_ t: Double) {
        current = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: Right: settings

    private var currentPreset: Preset? { store.preset(job.presetID) }

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            presetRow

            Card("Edit") {
                Row("Speed") {
                    Picker("Speed", selection: $job.settings.speed) {
                        ForEach([1, 1.5, 2, 4], id: \.self) { Text(FFmpegCommand.num($0) + "×").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    TextField("Speed", value: Binding(get: { job.settings.speed },
                                                      set: { job.settings.speed = min(100, max(0.1, $0)) }),
                              format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 44)
                        .help("Any speed from 0.1× to 100×")
                }
                Toggle("Remove audio", isOn: $job.settings.removeAudio)
                    .disabled(gif)
                Toggle("Remove metadata (date, location, device)", isOn: $job.settings.stripMetadata)
            }

            Card("Output") {
                Row("Format") {
                    Picker("Format", selection: $job.settings.format) {
                        ForEach(OutputFormat.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if !gif {
                    Row("Encoder") {
                        Picker("Encoder", selection: $job.settings.codec) {
                            ForEach(VideoCodec.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                    }
                    if job.settings.codec.usesCRF {
                        Row("Quality") {
                            Slider(value: Binding(get: { Double(job.settings.crf) },
                                                  set: { job.settings.crf = Int($0.rounded()) }),
                                   in: 14...32)
                            Text("CRF \(job.settings.crf)").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .trailing)
                        }
                        .help("Lower is better and bigger. 18 looks lossless, 23 is FFmpeg's default.")
                        Row("Encoding") {
                            Picker("Encoding speed", selection: $job.settings.encoderSpeed) {
                                ForEach(EncoderSpeed.allCases) { Text($0.label).tag($0) }
                            }
                            .labelsHidden()
                        }
                        .help("Slower makes a slightly smaller file at the same quality.")
                    } else if job.settings.codec.isHardware {
                        Row("Quality") {
                            Slider(value: Binding(get: { Double(job.settings.hardwareQuality) },
                                                  set: { job.settings.hardwareQuality = Int($0.rounded()) }),
                                   in: 30...90)
                            Text("\(job.settings.hardwareQuality)").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .trailing)
                        }
                        .help("Uses the Mac's video chip: very fast, files a bit larger. Higher is better.")
                    }
                }
                if copy {
                    Text("Keeps the video exactly as it is: fastest, no quality loss.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Row("Resolution") {
                        Picker("Resolution", selection: $job.settings.maxHeight) {
                            Text(originalSizeLabel).tag(0)
                            ForEach([2160, 1440, 1080, 720, 480, 360], id: \.self) { Text("Up to \($0)p").tag($0) }
                        }
                        .labelsHidden()
                    }
                    Row("Frame rate") {
                        Picker("Frame rate", selection: $job.settings.fps) {
                            Text(gif ? "15 fps" : originalFPSLabel).tag(0)
                            ForEach([60, 30, 24, 15, 10], id: \.self) { Text("\($0) fps").tag($0) }
                        }
                        .labelsHidden()
                    }
                }
                ForEach(FFmpegCommand.notes(spec), id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Card("Save") {
                Row("Folder") {
                    Menu {
                        Button("Same as Original") { job.settings.outputFolder = nil }
                        Button("Choose…", action: chooseFolder)
                    } label: {
                        Text(folderLabel).lineLimit(1).truncationMode(.middle)
                    }
                }
                Row("Add to name") {
                    TextField("Add to name", text: $job.settings.suffix, prompt: Text("e.g. (2x)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
                Toggle("Move original to Trash when done", isOn: $job.settings.trashOriginal)
                Row("Extra args") {
                    TextField("Extra FFmpeg options", text: $job.settings.extraArgs, prompt: Text("e.g. -tune animation"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                    Button { showCommand.toggle() } label: { Image(systemName: "terminal") }
                        .help("Show the full FFmpeg command")
                        .popover(isPresented: $showCommand, arrowEdge: .bottom) { commandPopover }
                }
                .help("Extra FFmpeg options, added just before the output file. Saved with presets.")
            }
        }
        .controlSize(.small)
    }

    private var presetRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Preset").font(.headline)
                Picker("Preset", selection: Binding(
                    get: { job.presetID },
                    set: { id in
                        job.presetID = id
                        if let p = store.preset(id) { job.settings = p.settings }
                    })) {
                    ForEach(store.presets) { Text($0.name).tag(Optional($0.id)) }
                    if job.presetID == nil { Text("Custom").tag(UUID?.none) }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                Menu {
                    Button("Save as New Preset…") {
                        newPresetName = ""
                        namingPreset = true
                    }
                    if let p = currentPreset {
                        Button("Update “\(p.name)” with These Settings") { store.updatePreset(p.id, settings: job.settings) }
                            .disabled(p.settings == job.settings)
                        Button("Delete “\(p.name)”", role: .destructive) { store.deletePreset(p.id) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Save, update or delete presets")
            }
            if let p = currentPreset, p.settings != job.settings {
                HStack(spacing: 6) {
                    Text("Changed from “\(p.name)”").foregroundStyle(.orange)
                    Button("Revert") { job.settings = p.settings }
                        .buttonStyle(.link)
                }
                .font(.caption)
            }
        }
    }

    private var commandPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(FFmpegCommand.commandLine(spec))
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(FFmpegCommand.commandLine(spec), forType: .string)
                    showCommand = false
                }
            }
        }
        .padding(14)
        .frame(width: 460)
    }

    // MARK: Bottom bar

    private var canConvert: Bool {
        job.inputExists && !FFmpegCommand.notes(spec).contains { $0.hasPrefix("The end") }
    }

    private var convertTitle: String {
        switch job.status {
        case .done: return "Convert Again"
        case .failed, .cancelled: return "Try Again"
        default: return "Convert"
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            status
                .frame(maxWidth: .infinity, alignment: .leading)
            if job.isActive {
                Button("Cancel") { store.cancel(job) }
            } else {
                if job.inputExists {
                    Button { confirmTrash = true } label: { Label("Trash Original…", systemImage: "trash") }
                        .help("Move the original file to the Trash")
                }
                if store.jobs.contains(where: { $0.status == .ready && $0.id != job.id }) {
                    Button("Use for All Waiting") {
                        store.apply(job.settings, presetID: job.presetID, toReadyExcept: job)
                    }
                    .help("Copy these settings (not the trim) to every other video that's waiting")
                }
                Button(convertTitle) { store.enqueue(job) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canConvert)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var status: some View {
        switch job.status {
        case .running:
            HStack(spacing: 8) {
                ProgressView(value: job.progress).frame(width: 220)
                Text("\(Int(job.progress * 100))%").monospacedDigit().foregroundStyle(.secondary)
            }
        case .queued:
            Text("Waiting for the video ahead of it…").foregroundStyle(.secondary)
        case .done:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("\(sizeText(job.inputSize)) → \(sizeText(job.outputSize))" + (job.message.map { " · \($0)" } ?? ""))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let out = job.output {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([out]) }
                    Button("Play") { NSWorkspace.shared.open(out) }
                }
            }
            .controlSize(.small)
        case .failed:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text(job.message ?? "Failed")
                    .lineLimit(2)
                    .help(job.message ?? "")
                if job.needsAccess {
                    Button("Privacy Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                    }
                }
                if let details = job.details {
                    Button("Details") { showDetails.toggle() }
                        .popover(isPresented: $showDetails, arrowEdge: .top) {
                            ScrollView {
                                Text(details)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                            .frame(width: 480, height: 180)
                        }
                }
            }
            .controlSize(.small)
        case .cancelled:
            Text("Cancelled").foregroundStyle(.secondary)
        case .ready:
            if !job.inputExists {
                Label(job.message ?? "The original was moved or deleted.", systemImage: "questionmark.folder")
                    .foregroundStyle(.secondary)
            } else {
                Text("Saves as “\(spec.output.lastPathComponent)”")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    // MARK: Helpers

    private var presetNameSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Preset").font(.headline)
            TextField("Name", text: $newPresetName, prompt: Text("e.g. Tutorial 1.5×"))
                .frame(width: 280)
                .onSubmit(savePreset)
            HStack {
                Spacer()
                Button("Cancel") { namingPreset = false }.keyboardShortcut(.cancelAction)
                Button("Save", action: savePreset)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func savePreset() {
        let name = newPresetName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        job.presetID = store.addPreset(name: name, settings: job.settings).id
        namingPreset = false
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { job.settings.outputFolder = url.path }
    }

    private var folderLabel: String {
        guard let f = job.settings.outputFolder else { return "Same as original" }
        return (f as NSString).abbreviatingWithTildeInPath
    }

    private var originalSizeLabel: String {
        if let w = job.media.width, let h = job.media.height { return "Original (\(w)×\(h))" }
        return "Original"
    }

    private var originalFPSLabel: String {
        if let f = job.media.frameRate { return "Original (\(Int(f.rounded())) fps)" }
        return "Original"
    }
}

/// A titled, rounded group of settings.
struct Card<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 9) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
    }
}

/// A label on the left and its control(s) on the right.
struct Row<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
            HStack(spacing: 6) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Text field for times like 1:05.5 that only commits valid values.
struct TimeField: View {
    @Binding var value: Double
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Time", text: $text, prompt: Text("0:00.0"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: 72)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onChange(of: value) { _, v in if !focused { text = TimeFormat.string(v) } }
            .onAppear { text = TimeFormat.string(value) }
    }

    private func commit() {
        if let v = TimeFormat.parse(text) { value = v }
        text = TimeFormat.string(value)
    }
}
