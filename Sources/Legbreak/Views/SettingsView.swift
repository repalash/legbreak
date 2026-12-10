import SwiftUI
import LegbreakCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            PresetSettings()
                .tabItem { Label("Presets", systemImage: "slider.horizontal.3") }
            FFmpegSettings()
                .tabItem { Label("FFmpeg", systemImage: "terminal") }
            AutomationSettings()
                .tabItem { Label("Automation", systemImage: "folder.badge.gearshape") }
        }
        .frame(width: 520)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Environment(AppStore.self) private var store
    @AppStorage("defaultPresetID") private var defaultPresetID = ""
    @AppStorage("autoStart") private var autoStart = false
    @AppStorage("notify") private var notify = true

    var body: some View {
        Form {
            Section {
                Picker("Default preset", selection: $defaultPresetID) {
                    ForEach(store.presets) { Text($0.name).tag($0.id.uuidString) }
                }
                Toggle(isOn: $autoStart) {
                    Text("Start converting right away")
                    Text("Otherwise new videos wait, so you can trim or change settings first.")
                }
            } header: {
                Text("New Videos")
            }

            Section {
                Toggle(isOn: $notify) {
                    Text("Notify when a conversion finishes")
                    Text("Only while Legbreak is in the background. Click the notification to show the file.")
                }
            } header: {
                Text("Notifications")
            }
        }
        .formStyle(.grouped)
        .frame(height: 270)
        .onAppear {
            if store.preset(UUID(uuidString: defaultPresetID)) == nil {
                defaultPresetID = store.defaultPreset.id.uuidString
            }
        }
    }
}

// MARK: - Presets

struct PresetSettings: View {
    @Environment(AppStore.self) private var store
    @AppStorage("defaultPresetID") private var defaultPresetID = ""
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(store.presets) { preset in
                        PresetRow(preset: preset, isDefault: preset.id == store.defaultPreset.id)
                            .tag(preset.id)
                            .contextMenu {
                                Button("Make Default") { defaultPresetID = preset.id.uuidString }
                                Button("Duplicate") { selection = store.duplicatePreset(preset.id)?.id }
                                Divider()
                                Button("Delete", role: .destructive) { delete(preset.id) }
                            }
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .onDeleteCommand { if let selection { delete(selection) } }

                // The classic +/− bar under a list
                HStack(spacing: 0) {
                    barButton("plus", help: "Duplicate the selected preset") {
                        if let id = selection ?? store.presets.first?.id { selection = store.duplicatePreset(id)?.id }
                    }
                    Divider().frame(height: 16)
                    barButton("minus", help: "Delete the selected preset") {
                        if let selection { delete(selection) }
                    }
                    .disabled(selection == nil)
                    Divider().frame(height: 16)
                    Spacer()
                    Button("Make Default") {
                        if let selection { defaultPresetID = selection.uuidString }
                    }
                    .disabled(selection == nil || selection == store.defaultPreset.id)
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8)
                }
                .frame(height: 24)
                .background(Color(nsColor: .controlBackgroundColor))
                .overlay(alignment: .top) { Divider() }
                .border(Color(nsColor: .separatorColor), width: 0.5)
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Double-click a name to rename it. To make a preset from your own settings, use the Preset menu in the inspector.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Restore Built-ins") { store.restoreBuiltIns() }
                    .help("Bring back any built-in preset you deleted or changed")
            }
        }
        .padding(20)
        .frame(height: 400)
    }

    private func barButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func delete(_ id: UUID) {
        let index = store.presets.firstIndex { $0.id == id } ?? 0
        store.deletePreset(id)
        selection = store.presets[min(index, store.presets.count - 1)].id
    }
}

private struct PresetRow: View {
    @Environment(AppStore.self) private var store
    let preset: Preset
    let isDefault: Bool
    @State private var name = ""
    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            if editing {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, f in if !f { commit() } }
                    .onExitCommand { editing = false }
            } else {
                Text(preset.name)
                    .onTapGesture(count: 2) {
                        name = preset.name
                        editing = true
                        focused = true
                    }
            }
            Spacer()
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            if isDefault {
                Text("Default")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        }
        .padding(.vertical, 2)
    }

    private var summary: String {
        let s = preset.settings
        var parts = [s.format.label]
        if s.format != .gif { parts.append(s.codec == .copy ? "Copy" : s.codec.label.replacingOccurrences(of: " (H.265)", with: "")) }
        if s.speed != 1 { parts.append(FFmpegCommand.num(s.speed) + "×") }
        if s.maxHeight > 0 { parts.append("\(s.maxHeight)p") }
        return parts.joined(separator: " · ")
    }

    private func commit() {
        guard editing else { return }
        store.renamePreset(preset.id, to: name)
        editing = false
    }
}

// MARK: - FFmpeg

struct FFmpegSettings: View {
    @AppStorage("ffmpegPath") private var ffmpegPath = ""
    @State private var copied = false

    var body: some View {
        let found = Tools.ffmpeg()
        Form {
            Section {
                LabeledContent("Status") {
                    if found != nil {
                        Label("Ready", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label(ffmpegPath.isEmpty ? "Not installed" : "Not found at that location",
                              systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                }
                if let found {
                    LabeledContent("Using") {
                        Text((found.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Custom location") {
                    HStack {
                        TextField("Custom location", text: $ffmpegPath, prompt: Text("Find automatically"))
                            .labelsHidden()
                        Button("Choose…", action: choose)
                    }
                }
            } footer: {
                Text("Legbreak looks in /opt/homebrew/bin, /usr/local/bin, /opt/local/bin and /usr/bin.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if found == nil {
                Section("Install FFmpeg") {
                    LabeledContent {
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("brew install ffmpeg", forType: .string)
                            copied = true
                        }
                    } label: {
                        Text("brew install ffmpeg")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        Text("Paste into Terminal. Needs Homebrew from brew.sh.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 300)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = "Choose the ffmpeg program"
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        if panel.runModal() == .OK, let url = panel.url { ffmpegPath = url.path }
    }
}

// MARK: - Automation

struct AutomationSettings: View {
    @State private var copied = false

    static let folderActionScript = """
    for f in "$@"; do
      case "$(basename "$f")" in
        .*) ;;
        *.[mM][oO][vV]) open -a Legbreak "$f" ;;
      esac
    done
    """

    var body: some View {
        Form {
            Section {
                Text("Open new screen recordings in Legbreak as soon as they appear. In Automator, make a Folder Action for your Desktop (or wherever recordings are saved), add a Run Shell Script step set to pass input as arguments, and paste this:")
                    .fixedSize(horizontal: false, vertical: true)

                Text(Self.folderActionScript)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))

                HStack {
                    Button("Open Automator") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Automator.app"))
                    }
                    Spacer()
                    Button(copied ? "Copied" : "Copy Script") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.folderActionScript, forType: .string)
                        copied = true
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } header: {
                Text("Open Recordings Automatically")
            } footer: {
                Text("Turn on “Start converting right away” in General to convert them with no clicks at all.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(height: 380)
    }
}
