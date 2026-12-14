import SwiftUI
import UserNotifications

@main
struct LegbreakApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = AppStore.shared

    var body: some Scene {
        Window("Legbreak", id: "main") {
            ContentView()
                .environment(store)
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            SidebarCommands()
            InspectorCommands()
            ClipCommands(store: store)
        }

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}

// MARK: - Menus

/// What the editor offers to the menu bar while a video is selected.
struct EditorActions {
    var togglePlay: () -> Void
    var markIn: () -> Void
    var markOut: () -> Void
    var removePart: () -> Void
    var restoreParts: () -> Void
    var hasRemovedParts: Bool
    var toggleCrop: () -> Void
    var isCropping: Bool
    var resetTrim: () -> Void
    var isTrimmed: Bool
}

private struct EditorActionsKey: FocusedValueKey { typealias Value = EditorActions }

extension FocusedValues {
    var editor: EditorActions? {
        get { self[EditorActionsKey.self] }
        set { self[EditorActionsKey.self] = newValue }
    }
}

struct ClipCommands: Commands {
    let store: AppStore
    @FocusedValue(\.editor) private var editor
    @AppStorage("compactLayout") private var compact = false

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Videos…") { store.openPanel() }
                .keyboardShortcut("o")
        }

        CommandGroup(before: .sidebar) {
            Picker("Layout", selection: $compact) {
                Text("Compact Layout").tag(true).keyboardShortcut("1", modifiers: .command)
                Text("Full Layout").tag(false).keyboardShortcut("2", modifiers: .command)
            }
            .pickerStyle(.inline)
            Divider()
        }

        CommandMenu("Clip") {
            Button("Play/Pause") { editor?.togglePlay() }
                .disabled(editor == nil)
            Divider()
            Button("Set Start to Playhead") { editor?.markIn() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(editor == nil)
            Button("Set End to Playhead") { editor?.markOut() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(editor == nil)
            Button("Remove Part at Playhead") { editor?.removePart() }
                .keyboardShortcut("x", modifiers: [.command, .option])
                .disabled(editor == nil)
            Button("Restore Removed Parts") { editor?.restoreParts() }
                .disabled(editor?.hasRemovedParts != true)
            Divider()
            Button(editor?.isCropping == true ? "Finish Cropping" : "Crop…") { editor?.toggleCrop() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(editor == nil)
            Divider()
            Button("Reset Trim") { editor?.resetTrim() }
                .disabled(editor?.isTrimmed != true)
            Divider()
            Button(store.selectedJob?.status == .done ? "Convert Again" : "Convert") {
                if let job = store.selectedJob { store.enqueue(job) }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(store.selectedJob?.canConvert != true)
            Button("Convert All Waiting") { store.enqueueAllReady() }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(store.readyCount == 0)
            Button("Cancel") { if let job = store.selectedJob { store.cancel(job) } }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(store.selectedJob?.isActive != true)
            Button("Move Original to Trash…") { if let job = store.selectedJob { store.requestTrash(job) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(store.selectedJob.map { $0.isActive || !$0.inputExists } ?? true)
            Divider()
            Button("Show Result in Finder") {
                if let out = store.selectedJob?.output { NSWorkspace.shared.activateFileViewerSelecting([out]) }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(store.selectedJob?.output == nil)
            Button("Clear Finished") { store.clearFinished() }
                .keyboardShortcut("k", modifiers: [.command, .option])
                .disabled(!store.hasFinished)
        }

        CommandGroup(replacing: .help) {
            Link("Legbreak on GitHub", destination: URL(string: "https://github.com/repalash/legbreak")!)
            Link("Report an Issue", destination: URL(string: "https://github.com/repalash/legbreak/issues/new/choose")!)
        }
    }
}

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Snapshots.isActive { Snapshots.run(); return }
        #endif
        if Notifier.available {
            UNUserNotificationCenter.current().delegate = self
            Notifier.requestPermission()
        }
    }

    // Files from Finder's Open With, the Dock icon, or `open -a Legbreak file.mov`
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppStore.shared.add(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppStore.shared.shutdown() }
    }

    // Clicking a "Converted" notification shows the file in Finder
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let path = response.notification.request.content.userInfo["path"] as? String {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
