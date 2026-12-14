import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import UserNotifications
import LegbreakCore

@Observable
final class Job: Identifiable {
    enum Status: Equatable { case ready, queued, running, done, failed, cancelled }

    let id = UUID()
    let input: URL
    var settings: ConversionSettings
    var presetID: UUID?
    var trimStart: Double = 0
    var trimEnd: Double?
    var cuts: [Cut] = []        // parts to leave out
    var crop: CropRect?         // the part of the picture to keep
    var media = MediaInfo()
    var status: Status = .ready
    var progress: Double = 0
    var output: URL?
    var message: String?
    var inputSize: Int64 = 0
    var outputSize: Int64 = 0
    var details: String?        // FFmpeg's own words, behind the Details button
    var needsAccess = false     // offer the Privacy Settings shortcut
    var startedAt: Date?        // for the time-left estimate
    var customCommand: String?  // the FFmpeg command edited by hand; nil = made from the settings
    var inputExists: Bool       // kept up to date so the window reacts when the file disappears
    @ObservationIgnored var cancelRequested = false

    init(input: URL, preset: Preset) {
        self.input = input
        self.settings = preset.settings
        self.presetID = preset.id
        self.inputSize = Int64((try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        self.inputExists = FileManager.default.fileExists(atPath: input.path)
    }

    /// Looks at the disk again and updates `inputExists` if it changed.
    @discardableResult
    func checkInput() -> Bool {
        let exists = FileManager.default.fileExists(atPath: input.path)
        if exists != inputExists { inputExists = exists }
        return exists
    }

    var name: String { input.lastPathComponent }
    var isActive: Bool { status == .queued || status == .running }
    var isFinished: Bool { status == .done || status == .failed || status == .cancelled }

    /// Rough time left while running, from how fast it has gone so far.
    var timeRemaining: TimeInterval? {
        guard status == .running, let startedAt, progress > 0.03 else { return nil }
        let elapsed = Date().timeIntervalSince(startedAt)
        return max(0, elapsed * (1 - progress) / progress)
    }

    /// "62% smaller" / "8% larger", once done.
    var sizeChange: String? {
        guard status == .done, inputSize > 0, outputSize > 0 else { return nil }
        let ratio = Double(outputSize) / Double(inputSize)
        let pct = Int((abs(1 - ratio) * 100).rounded())
        if pct == 0 { return "Same size" }
        return ratio < 1 ? "\(pct)% smaller" : "\(pct)% larger"
    }

    var canConvert: Bool {
        guard inputExists, !isActive else { return false }
        if let customCommand { return FFmpegCommand.parseCommand(customCommand) != nil }
        return FFmpegCommand.blockingProblem(spec) == nil
    }

    /// The command that will run: the hand-edited one, or the one made from the settings.
    var commandLine: String { customCommand ?? FFmpegCommand.commandLine(spec) }

    var spec: JobSpec {
        JobSpec(input: input, output: FFmpegCommand.outputURL(for: input, settings: settings),
                settings: settings, trimStart: trimStart, trimEnd: trimEnd, media: media, cuts: cuts, crop: crop)
    }
}

func fileSize(_ url: URL) -> Int64 {
    Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
}

func sizeText(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// MARK: - Finding FFmpeg

enum Tools {
    static let folders = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]

    static func ffmpeg() -> URL? {
        let fm = FileManager.default
        if let custom = UserDefaults.standard.string(forKey: "ffmpegPath"), !custom.isEmpty {
            let path = (custom as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        for folder in folders where fm.isExecutableFile(atPath: folder + "/ffmpeg") {
            return URL(fileURLWithPath: folder + "/ffmpeg")
        }
        return nil
    }

    static func ffprobe() -> URL? {
        guard let f = ffmpeg() else { return nil }
        let p = f.deletingLastPathComponent().appendingPathComponent("ffprobe")
        return FileManager.default.isExecutableFile(atPath: p.path) ? p : nil
    }
}

// MARK: - Reading a video's details

enum Probe {
    static func run(_ url: URL) async -> MediaInfo {
        var info = MediaInfo()
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration), d.isNumeric, d.seconds > 0 { info.duration = d.seconds }

        if let video = try? await asset.loadTracks(withMediaType: .video).first {
            if let geo = try? await video.load(.naturalSize, .preferredTransform) {
                let r = CGRect(origin: .zero, size: geo.0).applying(geo.1)
                info.width = Int(abs(r.width).rounded())
                info.height = Int(abs(r.height).rounded())
            }
            if let fr = try? await video.load(.nominalFrameRate), fr > 0 { info.frameRate = Double(fr) }
            if let fd = try? await video.load(.formatDescriptions).first,
               let bits = CMFormatDescriptionGetExtension(fd, extensionKey: "BitsPerComponent" as CFString) as? NSNumber,
               bits.intValue > 8 {
                info.is10Bit = true
            }
        }

        if let audio = try? await asset.loadTracks(withMediaType: .audio) {
            info.hasAudio = !audio.isEmpty
            if let track = audio.first, let fd = try? await track.load(.formatDescriptions).first {
                info.audioIsAAC = CMFormatDescriptionGetMediaSubType(fd) == kAudioFormatMPEG4AAC
            }
        }

        // Formats AVFoundation can't read (MKV, WebM…): ask ffprobe for the length
        if info.duration == nil, let probe = Tools.ffprobe() {
            info.duration = ffprobeDuration(probe, url)
            info.hasAudio = true
        }
        return info
    }

    private static func ffprobeDuration(_ probe: URL, _ url: URL) -> Double? {
        let p = Process()
        p.executableURL = probe
        p.arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Double(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// MARK: - Notifications

enum Notifier {
    static var available: Bool { Bundle.main.bundleIdentifier != nil }
    static var enabled: Bool { UserDefaults.standard.object(forKey: "notify") as? Bool ?? true }

    static func requestPermission() {
        guard available, enabled else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(_ job: Job, title: String, body: String, path: String?) {
        guard available, enabled, !(NSApp?.isActive ?? true) else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.subtitle = job.name
        c.body = body
        if let path { c.userInfo = ["path": path] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: job.id.uuidString, content: c, trigger: nil))
    }
}

// MARK: - Progress parsing

/// Collects FFmpeg's `-progress` output, which can arrive split across reads.
final class ProgressParser: @unchecked Sendable {
    private var pending = ""
    private let lock = NSLock()

    /// Returns the latest output position in seconds, if any arrived.
    func feed(_ data: Data) -> Double? {
        lock.lock(); defer { lock.unlock() }
        pending += String(decoding: data, as: UTF8.self)
        var latest: Double?
        while let nl = pending.firstIndex(of: "\n") {
            let line = pending[..<nl]
            pending = String(pending[pending.index(after: nl)...])
            if line.hasPrefix("out_time_us=") || line.hasPrefix("out_time_ms=") {
                if let us = Double(line.split(separator: "=").last ?? "") { latest = us / 1_000_000 }
            }
        }
        return latest
    }
}

final class TextCollector: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

// MARK: - The queue

@MainActor
@Observable
final class AppStore {
    static let shared = AppStore()

    var jobs: [Job] = []
    var selection: Job.ID?
    var presets: [Preset] = []
    /// A video whose original is about to be moved to the Trash; the window asks first.
    var pendingTrash: Job?

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var runningPartial: URL?

    init() {
        loadPresets()
        // Notice when a waiting file is moved or deleted by something else (e.g. a Folder Action script)
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in AppStore.shared.refreshFiles() }
        }
    }

    func refreshFiles() {
        for job in jobs where !job.isActive { job.checkInput() }
    }

    var selectedJob: Job? { jobs.first { $0.id == selection } }
    var activeCount: Int { jobs.filter(\.isActive).count }
    var readyCount: Int { jobs.filter { $0.status == .ready }.count }
    var hasFinished: Bool { jobs.contains { $0.isFinished } }

    // Presets

    private func loadPresets() {
        if let data = UserDefaults.standard.data(forKey: "presets"),
           let saved = try? JSONDecoder().decode([Preset].self, from: data), !saved.isEmpty {
            presets = saved
        } else {
            presets = Preset.builtIns
        }
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: "presets") }
    }

    var defaultPreset: Preset {
        let id = UserDefaults.standard.string(forKey: "defaultPresetID").flatMap(UUID.init(uuidString:))
        return presets.first { $0.id == id } ?? presets.first ?? Preset.builtIns[0]
    }

    func preset(_ id: UUID?) -> Preset? { presets.first { $0.id == id } }

    @discardableResult
    func addPreset(name: String, settings: ConversionSettings) -> Preset {
        let p = Preset(id: UUID(), name: name, settings: settings)
        presets.append(p)
        savePresets()
        return p
    }

    func updatePreset(_ id: UUID, settings: ConversionSettings) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].settings = settings
        savePresets()
    }

    func deletePreset(_ id: UUID) {
        presets.removeAll { $0.id == id }
        if presets.isEmpty { presets = Preset.builtIns }
        for job in jobs where job.presetID == id { job.presetID = nil }
        savePresets()
    }

    func renamePreset(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].name = name
        savePresets()
    }

    @discardableResult
    func duplicatePreset(_ id: UUID) -> Preset? {
        guard let p = preset(id) else { return nil }
        let copy = Preset(id: UUID(), name: p.name + " copy", settings: p.settings)
        presets.insert(copy, at: (presets.firstIndex { $0.id == id } ?? presets.count - 1) + 1)
        savePresets()
        return copy
    }

    func restoreBuiltIns() {
        for b in Preset.builtIns {
            if let i = presets.firstIndex(where: { $0.id == b.id }) { presets[i] = b } else { presets.append(b) }
        }
        savePresets()
    }

    // Adding files

    func add(_ urls: [URL]) {
        let autoStart = UserDefaults.standard.bool(forKey: "autoStart")
        var first: Job?
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            if let existing = jobs.first(where: { $0.input == url && !$0.isFinished }) {
                first = first ?? existing
                continue
            }
            let job = Job(input: url, preset: defaultPreset)
            jobs.append(job)
            first = first ?? job
            Task {
                job.media = await Probe.run(url)
                if autoStart && job.status == .ready { self.enqueue(job) }
            }
        }
        if let first { selection = first.id }
        if !urls.isEmpty { NSDocumentController.shared.noteNewRecentDocumentURL(urls[0]) }
        NSApp?.activate(ignoringOtherApps: true)
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .audiovisualContent]
        panel.message = "Choose videos to convert"
        panel.prompt = "Add"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    // Queue control

    func enqueue(_ job: Job) {
        guard job.status != .running else { return }
        guard job.checkInput() else { return markMissing(job) }
        job.status = .queued
        job.progress = 0
        job.message = nil
        job.details = nil
        job.needsAccess = false
        job.cancelRequested = false
        startNext()
    }

    func enqueueAllReady() {
        for job in jobs where job.status == .ready {
            if job.checkInput() { job.status = .queued } else { markMissing(job) }
        }
        startNext()
    }

    /// The file was moved or deleted after it was added (e.g. by another script): say so instead of doing nothing.
    private func markMissing(_ job: Job) {
        job.inputExists = false
        fail(job, "The original file is gone. It was moved or deleted after it was added, maybe by another script.")
    }

    private func fail(_ job: Job, _ message: String, details: String? = nil, access: Bool = false) {
        job.status = .failed
        job.message = message
        job.details = details
        job.needsAccess = access
    }

    /// Turns FFmpeg's error output into something readable. Returns the message and whether it's an access problem.
    static func explain(_ raw: String, input: URL) -> (String, Bool) {
        let r = raw.lowercased()
        if !FileManager.default.fileExists(atPath: input.path) {
            return ("The original was moved or deleted while converting.", false)
        }
        if r.contains("operation not permitted") || r.contains("permission denied") {
            return ("macOS blocked access to the file or the save folder. Allow Legbreak in Privacy & Security → Files and Folders, or choose another folder.", true)
        }
        if r.contains("no space left") { return ("The disk is full. Free up some space and try again.", false) }
        if r.contains("unknown encoder") || r.contains("encoder not found") || r.contains("videotoolbox") {
            return ("Your FFmpeg can't use this encoder. Pick a different one under Output.", false)
        }
        if r.contains("invalid data") || r.contains("moov atom not found") || r.contains("could not find codec") {
            return ("FFmpeg can't read this file. It may be damaged, not a video, or still being written.", false)
        }
        if r.contains("no such file") { return ("A file or folder FFmpeg needed doesn't exist anymore.", false) }
        if r.contains("unrecognized option") || r.contains("option not found") || r.contains("error parsing") {
            return ("FFmpeg didn't accept the options. Check the extra options under Advanced.", false)
        }
        return ("FFmpeg couldn't convert this file. See Details for its message.", false)
    }

    /// Moves the original to the Trash. Returns a short note for the window.
    @discardableResult
    func trashInput(_ job: Job) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: job.input.path) else {
            job.inputExists = false
            return "The original was already moved or deleted"
        }
        do {
            try fm.trashItem(at: job.input, resultingItemURL: nil)
            job.inputExists = false
            return "Original moved to Trash"
        } catch {
            return "Couldn't move the original to Trash: \(error.localizedDescription)"
        }
    }

    /// The Trash Original button.
    func trashOriginal(_ job: Job) {
        guard !job.isActive else { return }
        let note = trashInput(job)
        if job.status != .done { job.status = .ready; job.details = nil; job.needsAccess = false }
        job.message = note
    }

    /// Asks before moving the original to the Trash, unless the user turned that question off.
    func requestTrash(_ job: Job) {
        guard !job.isActive, job.inputExists else { return }
        if UserDefaults.standard.bool(forKey: "skipTrashConfirmation") { confirmTrash(job) } else { pendingTrash = job }
    }

    /// Moves the original to the Trash. A video that wasn't converted has nothing left to show, so it leaves the list.
    func confirmTrash(_ job: Job) {
        if job.status == .done {
            trashOriginal(job)
        } else {
            discard(job)
        }
    }

    /// Moves the original to the Trash without converting it, and removes it from the list.
    func discard(_ job: Job) {
        guard !job.isActive else { return }
        let index = jobs.firstIndex { $0.id == job.id } ?? 0
        let note = trashInput(job)
        guard !job.inputExists else {
            job.message = note
            return
        }
        jobs.removeAll { $0.id == job.id }
        if selection == job.id, !jobs.isEmpty { selection = jobs[min(index, jobs.count - 1)].id }
    }

    func apply(_ settings: ConversionSettings, presetID: UUID?, toReadyExcept job: Job) {
        for other in jobs where other.status == .ready && other.id != job.id {
            other.settings = settings
            other.presetID = presetID
        }
    }

    func cancel(_ job: Job) {
        switch job.status {
        case .running: job.cancelRequested = true; process?.terminate()
        case .queued: job.status = .ready
        default: break
        }
    }

    func remove(_ job: Job) {
        cancel(job)
        let index = jobs.firstIndex { $0.id == job.id } ?? 0
        jobs.removeAll { $0.id == job.id }
        if selection == job.id { selection = jobs.isEmpty ? nil : jobs[min(index, jobs.count - 1)].id }
    }

    func clearFinished() {
        jobs.removeAll { $0.isFinished }
        if selectedJob == nil { selection = jobs.first?.id }
    }

    private func startNext() {
        guard process == nil, let job = jobs.first(where: { $0.status == .queued }) else { return }
        run(job)
    }

    private func run(_ job: Job) {
        guard let ffmpeg = Tools.ffmpeg() else {
            job.status = .failed
            job.message = "FFmpeg not found. Install it with “brew install ffmpeg”, or set its location in Settings."
            startNext()
            return
        }

        // Checks before starting, so problems get a clear message instead of an FFmpeg error
        let fm = FileManager.default
        guard job.checkInput() else { markMissing(job); startNext(); return }
        guard fm.isReadableFile(atPath: job.input.path) else {
            fail(job, "macOS isn't letting Legbreak read this file. Allow it in Privacy & Security → Files and Folders.", access: true)
            startNext(); return
        }
        var spec = job.spec
        var custom: [String]?
        if let text = job.customCommand {
            guard let parsed = FFmpegCommand.parseCommand(text) else {
                fail(job, "The edited FFmpeg command needs an input (-i) and an output file at the end.")
                startNext(); return
            }
            custom = parsed.arguments
            spec.output = parsed.output
        }
        let final = spec.output
        let folder = final.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            fail(job, "Couldn't create the folder “\(folder.lastPathComponent)”.", details: error.localizedDescription, access: true)
            startNext(); return
        }
        guard fm.isWritableFile(atPath: folder.path) else {
            fail(job, "Legbreak can't save into “\(folder.lastPathComponent)”. Choose another folder under Save, or allow access in Privacy & Security.", access: true)
            startNext(); return
        }
        let partial = folder.appendingPathComponent(".partial-" + final.lastPathComponent)
        spec.output = partial
        let total = FFmpegCommand.expectedDuration(spec)

        let p = Process()
        p.executableURL = ffmpeg
        if let custom {
            // The edited command, plus what the app needs: progress output and the temporary file name
            p.arguments = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-nostats", "-progress", "pipe:1"]
                + custom + [partial.path]
        } else {
            p.arguments = FFmpegCommand.arguments(spec)
        }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        let parser = ProgressParser()
        let errors = TextCollector()
        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let t = parser.feed(data), let total, total > 0 else { return }
            Task { @MainActor in
                if job.status == .running { job.progress = min(1, max(job.progress, t / total)) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { errors.append(data) }
        }
        p.terminationHandler = { proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus
            let text = errors.text
            Task { @MainActor in
                self.finish(job, code: code, errorText: text, partial: partial, final: final)
            }
        }

        job.status = .running
        job.startedAt = Date()
        job.progress = 0
        job.output = nil
        job.message = nil
        job.details = nil
        job.needsAccess = false
        process = p
        runningPartial = partial
        do {
            try p.run()
        } catch {
            process = nil
            runningPartial = nil
            fail(job, "Couldn't start FFmpeg.", details: error.localizedDescription)
            startNext()
        }
    }

    private func finish(_ job: Job, code: Int32, errorText: String, partial: URL, final: URL) {
        process = nil
        runningPartial = nil
        let fm = FileManager.default

        if job.cancelRequested {
            try? fm.removeItem(at: partial)
            job.status = .cancelled
            job.message = "Cancelled"
        } else if code == 0, fm.fileExists(atPath: partial.path) {
            // Something may have claimed the name while we were converting
            let dest = FFmpegCommand.uniqueURL(final, avoiding: job.input)
            do {
                try fm.moveItem(at: partial, to: dest)
                if let date = try? job.input.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                    try? fm.setAttributes([.modificationDate: date], ofItemAtPath: dest.path)
                }
                job.output = dest
                job.outputSize = fileSize(dest)
                job.progress = 1
                job.status = .done
                var body = "\(sizeText(job.inputSize)) → \(sizeText(job.outputSize))"
                if job.settings.trashOriginal {
                    let note = trashInput(job)
                    job.message = note
                    if note == "Original moved to Trash" { body += " · original moved to Trash" }
                }
                Notifier.post(job, title: "Converted", body: body + ". Click to show it.", path: dest.path)
            } catch {
                try? fm.removeItem(at: partial)
                fail(job, "Couldn't save the finished file.", details: error.localizedDescription, access: true)
            }
        } else {
            try? fm.removeItem(at: partial)
            let lines = errorText.split(separator: "\n").suffix(6).joined(separator: "\n")
            let (message, access) = Self.explain(lines, input: job.input)
            fail(job, message, details: lines.isEmpty ? "FFmpeg stopped with code \(code)." : lines, access: access)
            job.checkInput()
            Notifier.post(job, title: "Conversion failed", body: message, path: nil)
        }
        startNext()
    }

    /// Called when the app quits: stop FFmpeg and remove its half-written file.
    func shutdown() {
        guard let p = process else { return }
        p.terminationHandler = nil
        p.terminate()
        p.waitUntilExit()
        if let partial = runningPartial { try? FileManager.default.removeItem(at: partial) }
    }
}
