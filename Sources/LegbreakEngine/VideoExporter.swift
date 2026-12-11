import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import LegbreakCore

/// One conversion for the AVFoundation engine.
public struct ExportRequest: @unchecked Sendable {
    public var asset: AVAsset
    public var output: URL
    public var settings: ConversionSettings
    public var trimStart: Double
    public var trimEnd: Double?

    public init(asset: AVAsset, output: URL, settings: ConversionSettings, trimStart: Double = 0, trimEnd: Double? = nil) {
        self.asset = asset
        self.output = output
        self.settings = settings
        self.trimStart = trimStart
        self.trimEnd = trimEnd
    }

    public init(input: URL, output: URL, settings: ConversionSettings, trimStart: Double = 0, trimEnd: Double? = nil) {
        self.init(asset: AVURLAsset(url: input), output: output, settings: settings, trimStart: trimStart, trimEnd: trimEnd)
    }
}

public enum ExportError: LocalizedError, Equatable {
    case noVideo
    case emptyRange
    case unsupported(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noVideo: return "This file has no video in it."
        case .emptyRange: return "The end of the trim must be after the start."
        case .unsupported(let what): return "This can't be saved as \(what)."
        case .failed(let why): return why
        }
    }
}

/// Converts with AVFoundation: trim, speed, H.264 or HEVC on the hardware encoder, a maximum height, a frame rate,
/// without audio or metadata, or as an animated GIF. No FFmpeg needed, so it works on iPhone and iPad.
public enum VideoExporter {
    /// The file extension the settings produce.
    public static func fileExtension(for settings: ConversionSettings) -> String { settings.format.rawValue }

    /// Whether the export copies the video as it is (fast, no quality loss): no re-encode was asked for and
    /// nothing needs one.
    public static func isPassthrough(_ s: ConversionSettings) -> Bool {
        s.format != .gif && s.codec == .copy && s.speed == 1 && s.maxHeight == 0 && s.fps == 0
    }

    /// Exports and returns the output URL. Cancel the calling task to stop; a half-written file is removed.
    @discardableResult
    public static func export(_ request: ExportRequest, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try? FileManager.default.removeItem(at: request.output)
        do {
            if request.settings.format == .gif {
                try await exportGIF(request, progress: progress)
            } else {
                try await exportMovie(request, progress: progress)
            }
        } catch {
            try? FileManager.default.removeItem(at: request.output)
            throw error
        }
        progress(1)
        return request.output
    }

    // MARK: Movies

    private static func timeRange(_ request: ExportRequest) async throws -> CMTimeRange {
        let duration = try await request.asset.load(.duration).seconds
        let start = max(0, request.trimStart)
        let end = min(request.trimEnd ?? duration, duration)
        guard end - start > 0.01 else { throw ExportError.emptyRange }
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                           end: CMTime(seconds: end, preferredTimescale: 600))
    }

    private static func exportMovie(_ request: ExportRequest, progress: @escaping @Sendable (Double) -> Void) async throws {
        let s = request.settings
        let asset = request.asset
        let range = try await timeRange(request)
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.noVideo }

        // The kept part, with or without audio, on a timeline starting at zero
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw ExportError.failed("Couldn't prepare the video.") }
        try video.insertTimeRange(range, of: sourceVideo, at: .zero)
        let transform = try await sourceVideo.load(.preferredTransform)
        video.preferredTransform = transform
        if !s.removeAudio {
            for sourceAudio in try await asset.loadTracks(withMediaType: .audio) {
                if let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try audio.insertTimeRange(range, of: sourceAudio, at: .zero)
                }
            }
        }
        let speed = max(0.1, min(100, s.speed))
        if speed != 1 {
            composition.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration),
                                       toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / speed))
        }

        let passthrough = isPassthrough(s)
        let hevc = s.codec == .hevc || s.codec == .hevcHardware
        let preset = passthrough ? AVAssetExportPresetPassthrough
            : hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: composition, presetName: preset) else {
            throw ExportError.unsupported(hevc ? "HEVC on this device" : "a movie")
        }
        let fileType: AVFileType = s.format == .mov ? .mov : .mp4
        guard session.supportedFileTypes.contains(fileType) else { throw ExportError.unsupported(s.format.label) }

        if !passthrough {
            let size = try await sourceVideo.load(.naturalSize)
            let nominal = Double(try await sourceVideo.load(.nominalFrameRate))
            if s.maxHeight > 0 || s.fps > 0 || speed != 1 {
                session.videoComposition = videoComposition(for: video, naturalSize: size, transform: transform,
                                                            duration: composition.duration, settings: s, sourceFPS: nominal)
            }
        }
        session.audioTimePitchAlgorithm = .spectral   // keeps the pitch when speeding up
        session.shouldOptimizeForNetworkUse = true
        if s.stripMetadata {
            session.metadata = []
            session.metadataItemFilter = .forSharing()
        } else {
            session.metadata = (try? await asset.load(.metadata)) ?? []
        }
        try await run(session, to: request.output, as: fileType, progress: progress)
    }

    /// Scales to the maximum height (never up, both sides even) and sets the frame rate. Speeding up keeps the
    /// source's frame rate, capped at 60, instead of multiplying it.
    static func videoComposition(for track: AVCompositionTrack, naturalSize: CGSize, transform: CGAffineTransform,
                                 duration: CMTime, settings s: ConversionSettings, sourceFPS: Double) -> AVVideoComposition {
        let box = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let oriented = CGSize(width: abs(box.width), height: abs(box.height))
        var scale: CGFloat = 1
        if s.maxHeight > 0, oriented.height > CGFloat(s.maxHeight) { scale = CGFloat(s.maxHeight) / oriented.height }
        let even = { (v: CGFloat) -> CGFloat in max(2, (v * scale / 2).rounded() * 2) }
        let render = CGSize(width: even(oriented.width), height: even(oriented.height))

        let fps = s.fps > 0 ? Double(s.fps) : min(60, sourceFPS > 0 ? sourceFPS.rounded() : 30)
        let composition = AVMutableVideoComposition()
        composition.renderSize = render
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        let placed = transform
            .concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
            .concatenating(CGAffineTransform(scaleX: render.width / oriented.width, y: render.height / oriented.height))
        layer.setTransform(placed, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }

    private static func run(_ session: AVAssetExportSession, to url: URL, as fileType: AVFileType,
                            progress: @escaping @Sendable (Double) -> Void) async throws {
        if #available(iOS 18, macOS 15, *) {
            let monitor = Task {
                for await state in session.states(updateInterval: 0.1) {
                    if case .exporting(let p) = state { progress(p.fractionCompleted) }
                }
            }
            defer { monitor.cancel() }
            do {
                try await session.export(to: url, as: fileType)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ExportError.failed(error.localizedDescription)
            }
        } else {
            session.outputURL = url
            session.outputFileType = fileType
            try await withTaskCancellationHandler {
                let poll = Task {
                    while !Task.isCancelled {
                        progress(Double(session.progress))
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                }
                defer { poll.cancel() }
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    session.exportAsynchronously { done.resume() }
                }
                switch session.status {
                case .completed: return
                case .cancelled: throw CancellationError()
                default: throw ExportError.failed(session.error?.localizedDescription ?? "The export failed.")
                }
            } onCancel: {
                session.cancelExport()
            }
        }
    }

    // MARK: GIF

    private static func exportGIF(_ request: ExportRequest, progress: @escaping @Sendable (Double) -> Void) async throws {
        let s = request.settings
        let range = try await timeRange(request)
        guard try await !request.asset.loadTracks(withMediaType: .video).isEmpty else { throw ExportError.noVideo }
        let speed = max(0.1, min(100, s.speed))
        let fps = Double(s.fps > 0 ? min(s.fps, 30) : 15)
        let maxHeight = CGFloat(s.maxHeight > 0 ? s.maxHeight : 480)
        let length = range.duration.seconds / speed
        let count = max(1, Int((length * fps).rounded()))

        let generator = AVAssetImageGenerator(asset: request.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxHeight * 4, height: maxHeight)
        let tolerance = CMTime(seconds: 0.5 / fps * speed, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let times = (0..<count).map {
            CMTime(seconds: range.start.seconds + Double($0) / fps * speed, preferredTimescale: 600)
        }

        guard let destination = CGImageDestinationCreateWithURL(request.output as CFURL, UTType.gif.identifier as CFString,
                                                                count, nil) else { throw ExportError.unsupported("a GIF") }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps,
                                                     kCGImagePropertyGIFUnclampedDelayTime: 1 / fps]] as CFDictionary
        var added = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard let image = try? result.image else { continue }
            CGImageDestinationAddImage(destination, image, frame)
            added += 1
            progress(Double(added) / Double(count) * 0.95)
        }
        guard added > 0, CGImageDestinationFinalize(destination) else { throw ExportError.failed("Couldn't write the GIF.") }
    }
}
