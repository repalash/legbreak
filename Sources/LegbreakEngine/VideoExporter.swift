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
    /// Parts to leave out, inside the trimmed range.
    public var cuts: [Cut]
    /// The part of the picture to keep; nil keeps all of it.
    public var crop: CropRect?

    public init(asset: AVAsset, output: URL, settings: ConversionSettings, trimStart: Double = 0, trimEnd: Double? = nil,
                cuts: [Cut] = [], crop: CropRect? = nil) {
        self.asset = asset
        self.output = output
        self.settings = settings
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.cuts = cuts
        self.crop = crop.flatMap { $0.isFull ? nil : $0.clamped }
    }

    public init(input: URL, output: URL, settings: ConversionSettings, trimStart: Double = 0, trimEnd: Double? = nil,
                cuts: [Cut] = [], crop: CropRect? = nil) {
        self.init(asset: AVURLAsset(url: input), output: output, settings: settings, trimStart: trimStart, trimEnd: trimEnd,
                  cuts: cuts, crop: crop)
    }
}

public enum ExportError: LocalizedError, Equatable {
    case noVideo
    case emptyRange
    case nothingLeft
    case unsupported(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noVideo: return "This file has no video in it."
        case .emptyRange: return "The end of the trim must be after the start."
        case .nothingLeft: return "Nothing is left once the removed parts are taken out."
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
    public static func isPassthrough(_ s: ConversionSettings, cuts: [Cut] = []) -> Bool {
        s.format != .gif && s.codec == .copy && s.speed == 1 && s.maxHeight == 0 && s.fps == 0 && cuts.isEmpty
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

    /// The kept pieces of the source, in order.
    private static func pieces(_ request: ExportRequest) async throws -> [CMTimeRange] {
        let duration = try await request.asset.load(.duration).seconds
        let start = max(0, request.trimStart)
        let end = min(request.trimEnd ?? duration, duration)
        guard end - start > 0.01 else { throw ExportError.emptyRange }
        let kept = Timeline.kept(start: start, end: end, cuts: request.cuts)
        guard !kept.isEmpty else { throw ExportError.nothingLeft }
        return kept.map {
            CMTimeRange(start: CMTime(seconds: $0.lowerBound, preferredTimescale: 600),
                        end: CMTime(seconds: $0.upperBound, preferredTimescale: 600))
        }
    }

    private static func exportMovie(_ request: ExportRequest, progress: @escaping @Sendable (Double) -> Void) async throws {
        let s = request.settings
        let asset = request.asset
        let pieces = try await pieces(request)
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.noVideo }

        // The kept pieces back to back, with or without audio, on a timeline starting at zero
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw ExportError.failed("Couldn't prepare the video.") }
        var cursor = CMTime.zero
        for piece in pieces {
            try video.insertTimeRange(piece, of: sourceVideo, at: cursor)
            cursor = cursor + piece.duration
        }
        let transform = try await sourceVideo.load(.preferredTransform)
        video.preferredTransform = transform
        if !s.removeAudio {
            for sourceAudio in try await asset.loadTracks(withMediaType: .audio) {
                if let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    var at = CMTime.zero
                    for piece in pieces {
                        try audio.insertTimeRange(piece, of: sourceAudio, at: at)
                        at = at + piece.duration
                    }
                }
            }
        }
        let total = cursor
        let speed = max(0.1, min(100, s.speed))
        if speed != 1 {
            composition.scaleTimeRange(CMTimeRange(start: .zero, duration: total),
                                       toDuration: CMTimeMultiplyByFloat64(total, multiplier: 1 / speed))
        }

        let passthrough = isPassthrough(s, cuts: pieces.count > 1 ? request.cuts : []) && request.crop == nil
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
            if s.maxHeight > 0 || s.fps > 0 || speed != 1 || request.crop != nil {
                session.videoComposition = videoComposition(for: video, naturalSize: size, transform: transform,
                                                            duration: composition.duration, settings: s, sourceFPS: nominal,
                                                            crop: request.crop)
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

    /// Crops, scales to the maximum height (never up, both sides even) and sets the frame rate. Speeding up keeps
    /// the source's frame rate, capped at 60, instead of multiplying it.
    static func videoComposition(for track: AVCompositionTrack, naturalSize: CGSize, transform: CGAffineTransform,
                                 duration: CMTime, settings s: ConversionSettings, sourceFPS: Double,
                                 crop: CropRect? = nil) -> AVVideoComposition {
        let box = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let upright = CGSize(width: abs(box.width), height: abs(box.height))
        // The kept part of the upright picture, in pixels
        let kept = (crop ?? .full).pixels(width: Int(upright.width.rounded()), height: Int(upright.height.rounded()))
        let keptRect = crop == nil ? CGRect(origin: .zero, size: upright)
            : CGRect(x: kept.x, y: kept.y, width: kept.width, height: kept.height)
        var scale: CGFloat = 1
        if s.maxHeight > 0, keptRect.height > CGFloat(s.maxHeight) { scale = CGFloat(s.maxHeight) / keptRect.height }
        let even = { (v: CGFloat) -> CGFloat in max(2, (v * scale / 2).rounded() * 2) }
        let render = CGSize(width: even(keptRect.width), height: even(keptRect.height))

        let fps = s.fps > 0 ? Double(s.fps) : min(60, sourceFPS > 0 ? sourceFPS.rounded() : 30)
        let composition = AVMutableVideoComposition()
        composition.renderSize = render
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        let placed = transform
            .concatenating(CGAffineTransform(translationX: -box.minX - keptRect.minX, y: -box.minY - keptRect.minY))
            .concatenating(CGAffineTransform(scaleX: render.width / keptRect.width, y: render.height / keptRect.height))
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
        let kept = try await pieces(request).map { $0.start.seconds...$0.end.seconds }
        guard try await !request.asset.loadTracks(withMediaType: .video).isEmpty else { throw ExportError.noVideo }
        let speed = max(0.1, min(100, s.speed))
        let fps = Double(s.fps > 0 ? min(s.fps, 30) : 15)
        let maxHeight = CGFloat(s.maxHeight > 0 ? s.maxHeight : 480)
        let length = Timeline.length(kept) / speed
        let count = max(1, Int((length * fps).rounded()))

        let generator = AVAssetImageGenerator(asset: request.asset)
        generator.appliesPreferredTrackTransform = true
        // Big enough that the cropped part still reaches the maximum height
        let cropHeight = CGFloat(request.crop?.height ?? 1)
        generator.maximumSize = CGSize(width: maxHeight / cropHeight * 4, height: maxHeight / cropHeight)
        let tolerance = CMTime(seconds: 0.5 / fps * speed, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        // Frames come only from the kept pieces
        let times = (0..<count).map {
            CMTime(seconds: Timeline.sourceTime(Double($0) / fps * speed, in: kept), preferredTimescale: 600)
        }

        guard let destination = CGImageDestinationCreateWithURL(request.output as CFURL, UTType.gif.identifier as CFString,
                                                                count, nil) else { throw ExportError.unsupported("a GIF") }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps,
                                                     kCGImagePropertyGIFUnclampedDelayTime: 1 / fps]] as CFDictionary
        var added = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard var image = try? result.image else { continue }
            if let crop = request.crop {
                let px = crop.pixels(width: image.width, height: image.height)
                if let cropped = image.cropping(to: CGRect(x: px.x, y: px.y, width: px.width, height: px.height)) { image = cropped }
            }
            CGImageDestinationAddImage(destination, image, frame)
            added += 1
            progress(Double(added) / Double(count) * 0.95)
        }
        guard added > 0, CGImageDestinationFinalize(destination) else { throw ExportError.failed("Couldn't write the GIF.") }
    }
}
