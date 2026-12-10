import SwiftUI
import LegbreakCore

/// Every setting for the selected video, as a grouped form in the inspector.
struct InspectorView: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job

    @State private var namingPreset = false
    @State private var newPresetName = ""
    @State private var showCommand = false

    private var gif: Bool { job.settings.format == .gif }
    private var copy: Bool { FFmpegCommand.isCopy(job.settings) }
    private var currentPreset: Preset? { store.preset(job.presetID) }
    private static let speeds: [Double] = [1, 1.5, 2, 4]
    private static let chooseFolderTag = "\u{1}choose"

    var body: some View {
        Form {
            presetSection
            editSection
            outputSection
            saveSection
            advancedSection
        }
        .formStyle(.grouped)
        .disabled(job.isActive)
        .sheet(isPresented: $namingPreset) { presetNameSheet }
    }

    // MARK: Preset

    private var presetSection: some View {
        Section {
            Picker("Preset", selection: Binding(
                get: { job.presetID },
                set: { id in
                    job.presetID = id
                    if let p = store.preset(id) { job.settings = p.settings }
                })) {
                ForEach(store.presets) { Text($0.name).tag(Optional($0.id)) }
                if job.presetID == nil {
                    Divider()
                    Text("Custom").tag(UUID?.none)
                }
            }

            if let p = currentPreset, p.settings != job.settings {
                HStack(spacing: 6) {
                    Circle().fill(.orange).frame(width: 6, height: 6)
                    Text("Edited")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Revert") { withAnimation { job.settings = p.settings } }
                    Button("Update Preset") { store.updatePreset(p.id, settings: job.settings) }
                        .help("Save these settings into “\(p.name)”")
                }
                .controlSize(.small)
            }
        } header: {
            HStack {
                Text("Preset")
                Spacer()
                Menu {
                    Button("Save as New Preset…") {
                        newPresetName = ""
                        namingPreset = true
                    }
                    if let p = currentPreset {
                        Button("Update “\(p.name)”") { store.updatePreset(p.id, settings: job.settings) }
                            .disabled(p.settings == job.settings)
                        Divider()
                        Button("Delete “\(p.name)”", role: .destructive) { store.deletePreset(p.id) }
                    }
                    Divider()
                    SettingsLink { Text("Manage Presets…") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Save, update or delete presets")
            }
        }
    }

    // MARK: Edit

    private var editSection: some View {
        Section("Edit") {
            LabeledContent("Speed") {
                HStack(spacing: 6) {
                    Picker("Speed", selection: $job.settings.speed) {
                        ForEach(Self.speeds, id: \.self) { Text(FFmpegCommand.num($0) + "×").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    TextField("Custom speed", value: Binding(get: { job.settings.speed },
                                                             set: { job.settings.speed = min(100, max(0.1, $0)) }),
                              format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 40)
                        .help("Any speed from 0.1× to 100×")
                }
            }
            .disabled(copy)

            Toggle(isOn: $job.settings.removeAudio) {
                Text("Remove Audio")
                if gif { Text("GIFs never have sound.") }
            }
            .disabled(gif)

            Toggle(isOn: $job.settings.stripMetadata) {
                Text("Remove Metadata")
                Text("Date, location and the device it was made on.")
            }
        }
    }

    // MARK: Output

    private var outputSection: some View {
        Section {
            Picker("Format", selection: $job.settings.format) {
                ForEach(OutputFormat.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            if !gif {
                Picker("Encoder", selection: $job.settings.codec) {
                    Section("Software") {
                        Text(VideoCodec.h264.label).tag(VideoCodec.h264)
                        Text(VideoCodec.hevc.label).tag(VideoCodec.hevc)
                    }
                    Section("Hardware — faster, larger files") {
                        Text(VideoCodec.h264Hardware.label).tag(VideoCodec.h264Hardware)
                        Text(VideoCodec.hevcHardware.label).tag(VideoCodec.hevcHardware)
                    }
                    Divider()
                    Text(VideoCodec.copy.label).tag(VideoCodec.copy)
                }

                if job.settings.codec.usesCRF {
                    qualitySlider(value: Binding(get: { Double(46 - job.settings.crf) },
                                                 set: { job.settings.crf = 46 - Int($0.rounded()) }),
                                  range: 14...32,
                                  readout: "\(crfDescription) · CRF \(job.settings.crf)",
                                  help: "Lower CRF is better and bigger. 18 looks lossless, 23 is FFmpeg's default.")
                    Picker("Encoding Speed", selection: $job.settings.encoderSpeed) {
                        ForEach(EncoderSpeed.allCases) { Text($0.label).tag($0) }
                    }
                    .help("Slower makes a slightly smaller file at the same quality.")
                } else if job.settings.codec.isHardware {
                    qualitySlider(value: Binding(get: { Double(job.settings.hardwareQuality) },
                                                 set: { job.settings.hardwareQuality = Int($0.rounded()) }),
                                  range: 30...90,
                                  readout: "\(job.settings.hardwareQuality)",
                                  help: "Uses the Mac's media engine: very fast, files a bit larger. Higher is better.")
                }
            }

            if !copy {
                Picker("Resolution", selection: $job.settings.maxHeight) {
                    Text(originalSizeLabel).tag(0)
                    Divider()
                    ForEach([2160, 1440, 1080, 720, 480, 360], id: \.self) { Text("Up to \($0)p").tag($0) }
                }
                Picker("Frame Rate", selection: $job.settings.fps) {
                    Text(gif ? "15 fps" : originalFPSLabel).tag(0)
                    Divider()
                    ForEach([60, 30, 24, 15, 10], id: \.self) { Text("\($0) fps").tag($0) }
                }
            }
        } header: {
            Text("Output")
        } footer: {
            footerNotes
        }
    }

    @ViewBuilder
    private var footerNotes: some View {
        let notes = FFmpegCommand.notes(job.spec)
        if copy || !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if copy {
                    Text("Keeps the video exactly as it is: fastest, with no quality loss.")
                        .foregroundStyle(.secondary)
                }
                ForEach(notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func qualitySlider(value: Binding<Double>, range: ClosedRange<Double>, readout: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Quality") {
                Text(readout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 1) {
                Text("Quality")
            } minimumValueLabel: {
                Text("Smaller").font(.caption).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("Better").font(.caption).foregroundStyle(.secondary)
            }
            .labelsHidden()
        }
        .help(help)
    }

    private var crfDescription: String {
        switch job.settings.crf {
        case ...17: return "Lossless look"
        case ...21: return "High"
        case ...25: return "Good"
        case ...29: return "Medium"
        default: return "Low"
        }
    }

    // MARK: Save

    private var saveSection: some View {
        Section("Save") {
            Picker("Folder", selection: Binding(
                get: { job.settings.outputFolder ?? "" },
                set: { value in
                    if value == Self.chooseFolderTag {
                        DispatchQueue.main.async(execute: chooseFolder)
                    } else {
                        job.settings.outputFolder = value.isEmpty ? nil : value
                    }
                })) {
                folderLabel(nil).tag("")
                if let custom = job.settings.outputFolder {
                    folderLabel(custom).tag(custom)
                }
                Divider()
                Text("Choose…").tag(Self.chooseFolderTag)
            }

            TextField("Add to Name", text: $job.settings.suffix, prompt: Text("e.g. (2x)"))

            Toggle(isOn: $job.settings.trashOriginal) {
                Text("Move Original to Trash")
                Text("Only after the new file was saved.")
            }
        }
    }

    private func folderLabel(_ path: String?) -> some View {
        let shown = path ?? job.input.deletingLastPathComponent().path
        let icon = NSWorkspace.shared.icon(forFile: (shown as NSString).expandingTildeInPath)
        icon.size = NSSize(width: 16, height: 16)
        let name = FileManager.default.displayName(atPath: (shown as NSString).expandingTildeInPath)
        return Label {
            Text(path == nil ? "Same as Original (\(name))" : name)
        } icon: {
            Image(nsImage: icon)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where converted videos are saved"
        if panel.runModal() == .OK, let url = panel.url { job.settings.outputFolder = url.path }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section {
            TextField("Extra Options", text: $job.settings.extraArgs, prompt: Text("-tune animation"))
                .font(.system(.body, design: .monospaced))
                .help("Extra FFmpeg options, added just before the output file. Saved with presets.")
            LabeledContent("FFmpeg Command") {
                Button("Show…") { showCommand.toggle() }
                    .popover(isPresented: $showCommand, arrowEdge: .leading) { commandPopover }
            }
        } header: {
            Text("Advanced")
        }
    }

    private var commandPopover: some View {
        let command = FFmpegCommand.commandLine(job.spec)
        return VStack(alignment: .leading, spacing: 10) {
            Text("FFmpeg Command").font(.headline)
            ScrollView {
                Text(command)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 180)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            HStack {
                Text("Paste it into Terminal to run it yourself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    showCommand = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 460)
    }

    // MARK: Helpers

    private var presetNameSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Save as New Preset").font(.headline)
                Text("Saves everything except the trim, including the save folder and name.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Name", text: $newPresetName, prompt: Text("e.g. Tutorial at 1.5×"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(savePreset)
            HStack {
                Spacer()
                Button("Cancel") { namingPreset = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: savePreset)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func savePreset() {
        let name = newPresetName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        job.presetID = store.addPreset(name: name, settings: job.settings).id
        namingPreset = false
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
