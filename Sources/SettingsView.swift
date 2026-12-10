import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage("defaultPresetID") private var defaultPresetID = ""
    @AppStorage("autoStart") private var autoStart = false
    @AppStorage("notify") private var notify = true
    @AppStorage("ffmpegPath") private var ffmpegPath = ""
    @State private var copied = false

    static let folderActionScript = """
    for f in "$@"; do
      case "$(basename "$f")" in
        .*) ;;
        *.[mM][oO][vV]) open -a QuickClip "$f" ;;
      esac
    done
    """

    var body: some View {
        Form {
            Section("When a video is opened") {
                Picker("Start with preset", selection: $defaultPresetID) {
                    ForEach(store.presets) { Text($0.name).tag($0.id.uuidString) }
                }
                Toggle(isOn: $autoStart) {
                    Text("Start converting right away")
                    Text("Otherwise it waits so you can trim or change settings first.")
                }
                Toggle("Notify when a conversion finishes in the background", isOn: $notify)
            }

            Section("Presets") {
                ForEach(store.presets) { preset in
                    HStack {
                        Text(preset.name)
                        Spacer()
                        Button(role: .destructive) { store.deletePreset(preset.id) } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Delete this preset")
                    }
                }
                Button("Restore Built-in Presets") { store.restoreBuiltIns() }
            }

            Section("FFmpeg") {
                LabeledContent("Using") {
                    if let path = Tools.ffmpeg()?.path {
                        Text(path).foregroundStyle(.secondary).textSelection(.enabled)
                    } else {
                        Text("Not found. Install it with: brew install ffmpeg").foregroundStyle(.red)
                    }
                }
                TextField("Custom location", text: $ffmpegPath, prompt: Text("Find automatically"))
            }

            Section {
                Text("To open new screen recordings here as soon as they appear, add a Folder Action to your Desktop (or wherever recordings are saved) with a Run Shell Script step set to pass input as arguments, containing:")
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.folderActionScript)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy Script") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.folderActionScript, forType: .string)
                    copied = true
                }
            } header: {
                Text("Open recordings automatically")
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 640)
        .onAppear {
            if store.preset(UUID(uuidString: defaultPresetID)) == nil {
                defaultPresetID = store.defaultPreset.id.uuidString
            }
        }
    }
}
