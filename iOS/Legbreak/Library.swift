import SwiftUI
import Photos
import AVFoundation
import LegbreakCore
import LegbreakEngine

/// A video to edit: from Photos (so the original can go to Recently Deleted afterwards) or from Files.
struct Clip: Identifiable, Hashable {
    let id: String
    let asset: PHAsset?
    let fileURL: URL?

    init(asset: PHAsset) {
        id = asset.localIdentifier
        self.asset = asset
        fileURL = nil
    }

    init(file: URL) {
        id = file.path
        asset = nil
        fileURL = file
    }

    var duration: Double? { asset?.duration }
    var created: Date? { asset?.creationDate }

    /// A name for the exported file, like "Screen Recording 2026-12-10 at 14.32.08".
    var baseName: String {
        if let fileURL { return fileURL.deletingPathExtension().lastPathComponent }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let kind = asset.map { Library.isScreenRecording($0) } == true ? "Screen Recording" : "Video"
        return "\(kind) \(f.string(from: created ?? Date()))"
    }

    var title: String {
        guard let created else { return fileURL?.lastPathComponent ?? "Video" }
        return created.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}

/// One export: progress while it runs, then the file to share.
@MainActor
@Observable
final class ExportJob: Identifiable {
    enum State: Equatable { case exporting, saving, done, failed(String), cancelled }

    let id = UUID()
    let clip: Clip
    let settings: ConversionSettings
    var progress: Double = 0
    var state: State = .exporting
    var output: URL?
    var savedToPhotos = false
    var originalDeleted = false
    var note: String?
    @ObservationIgnored var task: Task<Void, Never>?

    init(clip: Clip, settings: ConversionSettings) {
        self.clip = clip
        self.settings = settings
    }

    var isRunning: Bool { state == .exporting || state == .saving }
    var name: String { output?.lastPathComponent ?? clip.baseName }
}

@MainActor
@Observable
final class Library {
    enum Source: String, CaseIterable, Identifiable {
        case recordings = "Screen Recordings"
        case videos = "All Videos"
        var id: String { rawValue }
    }

    var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    var source: Source = .recordings { didSet { reload() } }
    var assets: [PHAsset] = []
    var jobs: [ExportJob] = []
    var settings: ConversionSettings { didSet { saveSettings() } }
    var saveToPhotos: Bool { didSet { UserDefaults.standard.set(saveToPhotos, forKey: "saveToPhotos") } }

    var canReadPhotos: Bool { authorization == .authorized || authorization == .limited }

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "lastSettings"),
           let saved = try? JSONDecoder().decode(ConversionSettings.self, from: data) {
            settings = saved
        } else {
            settings = ConversionSettings()
        }
        saveToPhotos = defaults.object(forKey: "saveToPhotos") as? Bool ?? true
        #if DEBUG
        // Videos added to a simulator aren't screen recordings
        if ProcessInfo.processInfo.arguments.contains("-LegbreakAllVideos") { source = .videos }
        #endif
        reload()
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "lastSettings") }
    }

    // MARK: Photos

    func requestAccess() async {
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        reload()
    }

    func reload() {
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard canReadPhotos else { assets = []; return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 500
        let result: PHFetchResult<PHAsset>
        if source == .recordings {
            let albums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: Self.screenRecordingsAlbum, options: nil)
            guard let album = albums.firstObject else { assets = []; return }
            result = PHAsset.fetchAssets(in: album, options: options)
        } else {
            result = PHAsset.fetchAssets(with: .video, options: options)
        }
        var found: [PHAsset] = []
        found.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in found.append(asset) }
        assets = found
    }

    // Photos has marked screen recordings since iOS 14, but the names for these values only appear in the
    // newest SDKs, so they're spelled out to keep the app building with older Xcode versions.
    /// `PHAssetCollectionSubtype.smartAlbumScreenRecordings`
    nonisolated static let screenRecordingsAlbum = PHAssetCollectionSubtype(rawValue: 220)!
    /// `PHAssetMediaSubtype.videoScreenRecording`
    nonisolated static let screenRecordingSubtype = PHAssetMediaSubtype(rawValue: 1 << 19)

    nonisolated static func isScreenRecording(_ asset: PHAsset) -> Bool {
        asset.mediaSubtypes.contains(screenRecordingSubtype)
    }

    /// Opens a Photos video for playing and exporting, downloading it from iCloud if needed.
    func avAsset(for clip: Clip) async throws -> AVAsset {
        if let url = clip.fileURL { return AVURLAsset(url: url) }
        guard let asset = clip.asset else { throw ExportError.noVideo }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let avAsset {
                    continuation.resume(returning: avAsset)
                } else {
                    let error = info?[PHImageErrorKey] as? Error ?? ExportError.failed("Couldn't open this video.")
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: Exporting

    /// Starts an export and returns its job, which shows its progress.
    @discardableResult
    func export(_ clip: Clip, asset: AVAsset, settings: ConversionSettings, trimStart: Double, trimEnd: Double?,
                cuts: [Cut] = [], crop: CropRect? = nil) -> ExportJob {
        let job = ExportJob(clip: clip, settings: settings)
        jobs.insert(job, at: 0)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suffix = settings.speed != 1 ? " (\(FFmpegCommand.num(settings.speed))x)" : ""
        let output = FFmpegCommand.uniqueURL(folder.appendingPathComponent(clip.baseName + suffix)
            .appendingPathExtension(VideoExporter.fileExtension(for: settings)))
        let request = ExportRequest(asset: asset, output: output, settings: settings, trimStart: trimStart, trimEnd: trimEnd,
                                    cuts: cuts, crop: crop)
        let save = saveToPhotos

        job.task = Task {
            // Keep going for a while if the app is sent to the background
            let background = UIApplication.shared.beginBackgroundTask(withName: "Export")
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                try await VideoExporter.export(request) { value in
                    Task { @MainActor in if job.state == .exporting { job.progress = value } }
                }
                job.output = output
                job.progress = 1
                if save {
                    job.state = .saving
                    try await Self.saveToPhotos(output, isGIF: settings.format == .gif)
                    job.savedToPhotos = true
                }
                job.state = .done
                if settings.trashOriginal, clip.asset != nil { await deleteOriginal(of: job) }
            } catch is CancellationError {
                job.state = .cancelled
            } catch {
                job.state = .failed(error.localizedDescription)
            }
        }
        return job
    }

    func cancel(_ job: ExportJob) {
        job.task?.cancel()
    }

    func clearFinished() {
        jobs.removeAll { !$0.isRunning }
    }

    private static func saveToPhotos(_ file: URL, isGIF: Bool) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: isGIF ? .photo : .video, fileURL: file, options: nil)
        }
    }

    // MARK: Deleting originals

    /// Moves the original to Recently Deleted. iOS asks first; saying no leaves it where it is.
    @discardableResult
    func deleteOriginal(_ clip: Clip) async -> Bool {
        guard let asset = clip.asset else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets([asset] as NSArray)
            }
            assets.removeAll { $0.localIdentifier == asset.localIdentifier }
            return true
        } catch {
            return false
        }
    }

    func deleteOriginal(of job: ExportJob) async {
        if await deleteOriginal(job.clip) {
            job.originalDeleted = true
            job.note = "Original moved to Recently Deleted"
        } else {
            job.note = "The original was kept"
        }
    }
}
