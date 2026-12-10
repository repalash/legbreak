import SwiftUI
import LegbreakCore

// Controls shared by the full layout's inspector and the compact layout.

/// Picks a preset; choosing one replaces the video's settings.
struct PresetPicker: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job

    var body: some View {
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
    }
}

/// The preset actions menu: save, update, delete, manage.
struct PresetMenu: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        Menu {
            Button("Save as New Preset…") {
                name = ""
                naming = true
            }
            if let p = store.preset(job.presetID) {
                Button("Update “\(p.name)”") { store.updatePreset(p.id, settings: job.settings) }
                    .disabled(p.settings == job.settings)
                if p.settings != job.settings {
                    Button("Revert to “\(p.name)”") { job.settings = p.settings }
                }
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
        .sheet(isPresented: $naming) { sheet }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Save as New Preset").font(.headline)
                Text("Saves everything except the trim, including the save folder and name.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Name", text: $name, prompt: Text("e.g. Tutorial at 1.5×"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel") { naming = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        job.presetID = store.addPreset(name: trimmed, settings: job.settings).id
        naming = false
    }
}

/// Shown when the settings no longer match the chosen preset.
struct PresetEditedRow: View {
    @Environment(AppStore.self) private var store
    @Bindable var job: Job

    var body: some View {
        if let p = store.preset(job.presetID), p.settings != job.settings {
            HStack(spacing: 6) {
                Circle().fill(.orange).frame(width: 6, height: 6)
                Text("Edited").foregroundStyle(.secondary)
                Spacer()
                Button("Revert") { withAnimation { job.settings = p.settings } }
                Button("Update Preset") { store.updatePreset(p.id, settings: job.settings) }
                    .help("Save these settings into “\(p.name)”")
            }
            .controlSize(.small)
        }
    }
}

/// 1×, 1.5×, 2×, 4× plus a field for any speed.
struct SpeedControl: View {
    @Bindable var job: Job
    static let speeds: [Double] = [1, 1.5, 2, 4]

    var body: some View {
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
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
                .help("Any speed from 0.1× to 100×")
        }
        .disabled(FFmpegCommand.isCopy(job.settings))
    }
}

/// Where the converted file goes: next to the original, a folder chosen before, or a new one.
struct FolderPicker: View {
    @Bindable var job: Job
    var title = "Folder"
    private static let chooseTag = "\u{1}choose"

    var body: some View {
        Picker(title, selection: Binding(
            get: { job.settings.outputFolder ?? "" },
            set: { value in
                if value == Self.chooseTag {
                    DispatchQueue.main.async(execute: choose)
                } else {
                    job.settings.outputFolder = value.isEmpty ? nil : value
                }
            })) {
            label(nil).tag("")
            if let custom = job.settings.outputFolder {
                label(custom).tag(custom)
            }
            Divider()
            Text("Choose…").tag(Self.chooseTag)
        }
    }

    private func label(_ path: String?) -> some View {
        let shown = ((path ?? job.input.deletingLastPathComponent().path) as NSString).expandingTildeInPath
        let icon = NSWorkspace.shared.icon(forFile: shown)
        icon.size = NSSize(width: 16, height: 16)
        let name = FileManager.default.displayName(atPath: shown)
        return Label {
            Text(path == nil ? "Same as Original (\(name))" : name)
        } icon: {
            Image(nsImage: icon)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where converted videos are saved"
        if panel.runModal() == .OK, let url = panel.url { job.settings.outputFolder = url.path }
    }
}

/// The exact FFmpeg command, editable. Once edited, the edited command is what runs.
struct CommandEditor: View {
    @Bindable var job: Job
    var minHeight: CGFloat = 70
    @State private var copied = false

    private var generated: String { FFmpegCommand.commandLine(job.spec) }
    private var edited: Bool { job.customCommand != nil }
    private var valid: Bool { job.customCommand.map { FFmpegCommand.parseCommand($0) != nil } ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: Binding(
                get: { job.customCommand ?? generated },
                set: { job.customCommand = $0 == generated ? nil : $0 }))
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .frame(minHeight: minHeight, maxHeight: 160)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(!valid ? Color.red : edited ? Color.orange : Color(nsColor: .separatorColor),
                                  lineWidth: edited ? 1.5 : 1))
                .accessibilityLabel("FFmpeg command")

            HStack(spacing: 8) {
                if !valid {
                    Label("Needs -i and an output file at the end", systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                } else if edited {
                    Label("Edited: this command runs, settings changes don't apply", systemImage: "pencil")
                        .foregroundStyle(.orange)
                } else {
                    Text("Edit it to run your own command.")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if edited {
                    Button("Reset") { job.customCommand = nil }
                        .help("Go back to the command made from the settings")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.commandLine, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy the command to paste into Terminal")
            }
            .font(.caption)
            .controlSize(.small)
            .lineLimit(1)
        }
    }
}

/// The right-click menu for a video, in the sidebar and the compact queue.
struct JobMenu: View {
    @Environment(AppStore.self) private var store
    let job: Job

    var body: some View {
        if job.isActive {
            Button("Cancel") { store.cancel(job) }
        } else if job.inputExists {
            Button(job.status == .done ? "Convert Again" : "Convert") { store.enqueue(job) }
                .disabled(!job.canConvert)
        }
        if let out = job.output {
            Divider()
            Button("Open Result") { NSWorkspace.shared.open(out) }
            Button("Show Result in Finder") { NSWorkspace.shared.activateFileViewerSelecting([out]) }
        }
        if job.inputExists {
            Divider()
            Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.input]) }
            if !job.isActive {
                Button("Move Original to Trash…") { store.requestTrash(job) }
            }
        }
        Divider()
        Button("Remove from List") { store.remove(job) }
    }
}
