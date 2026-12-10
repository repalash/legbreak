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
                .frame(minWidth: 900, minHeight: 560)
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

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Videos…") { store.openPanel() }
                .keyboardShortcut("o")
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
