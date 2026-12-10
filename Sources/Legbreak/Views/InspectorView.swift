import SwiftUI
import LegbreakCore

/// Every setting for the selected video, as a grouped form in the inspector.
struct InspectorView: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job


    private var gif: Bool { job.settings.format == .gif }
    private var copy: Bool { FFmpegCommand.isCopy(job.settings) }
    private var currentPreset: Preset? { store.preset(job.presetID) }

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
    }

    // MARK: Preset

    private var presetSection: some View {
        Section {
            LabeledContent("Preset") {
                HStack(spacing: 4) {
                    PresetPicker(job: job)
                        .labelsHidden()
                        .fixedSize()
                    PresetMenu(job: job)
                }
            }
            PresetEditedRow(job: job)
        }
    }

    // MARK: Edit

    private var editSection: some View {
        Section("Edit") {
            LabeledContent("Speed") { SpeedControl(job: job) }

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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func qualitySlider(value: Binding<Double>, range: ClosedRange<Double>, readout: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Quality") {
                Text(readout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range) {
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
            FolderPicker(job: job)

            TextField("Add to Name", text: $job.settings.suffix, prompt: Text("e.g. (2x)"))

            Toggle(isOn: $job.settings.trashOriginal) {
                Text("Move Original to Trash")
                Text("Only after the new file was saved.")
            }
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section {
            TextField("Extra Options", text: $job.settings.extraArgs, prompt: Text("-tune animation"))
                .font(.system(.body, design: .monospaced))
                .help("Extra FFmpeg options, added just before the output file. Saved with presets.")
            CommandEditor(job: job)
        } header: {
            Text("Advanced")
        } footer: {
            Text("The command is updated as you change settings. Copy it to run in Terminal, or edit it here.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Helpers

    private var originalSizeLabel: String {
        if let w = job.media.width, let h = job.media.height { return "Original (\(w)×\(h))" }
        return "Original"
    }

    private var originalFPSLabel: String {
        if let f = job.media.frameRate { return "Original (\(Int(f.rounded())) fps)" }
        return "Original"
    }
}
