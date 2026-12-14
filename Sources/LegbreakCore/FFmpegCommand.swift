import Foundation

public struct JobSpec: Sendable {
    public var input: URL
    public var output: URL
    public var settings: ConversionSettings
    public var trimStart: Double
    public var trimEnd: Double?
    public var media: MediaInfo
    /// Parts to leave out, inside the trimmed range.
    public var cuts: [Cut]
    /// The part of the picture to keep; nil keeps all of it.
    public var crop: CropRect?

    public init(input: URL, output: URL, settings: ConversionSettings, trimStart: Double = 0,
                trimEnd: Double? = nil, media: MediaInfo = MediaInfo(), cuts: [Cut] = [], crop: CropRect? = nil) {
        self.input = input
        self.output = output
        self.settings = settings
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.media = media
        self.cuts = cuts
        self.crop = crop.flatMap { $0.isFull ? nil : $0.clamped }
    }

    /// The kept pieces, or nil when the length isn't known yet.
    public var pieces: [ClosedRange<Double>]? {
        guard let end = trimEnd ?? media.duration else { return nil }
        return Timeline.kept(start: max(0, trimStart), end: end, cuts: cuts)
    }
}

/// Turns settings into FFmpeg arguments. No UI or AppKit here, so it can be tested on its own.
public enum FFmpegCommand {
    public static func num(_ d: Double) -> String {
        var s = String(format: "%.3f", d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    public static func isCopy(_ s: ConversionSettings) -> Bool { s.codec == .copy && s.format != .gif }

    /// Removed parts that only shorten the ends become a plain trim, so the simple, fast command is used.
    /// When parts come out of the middle, copying isn't possible, so it re-encodes with H.264.
    public static func resolved(_ spec: JobSpec) -> JobSpec {
        var spec = spec
        // Cropping changes the picture, so it can't be copied as it is
        if spec.crop != nil, spec.settings.codec == .copy { spec.settings.codec = .h264 }
        guard !spec.cuts.isEmpty, let pieces = spec.pieces, !pieces.isEmpty else { return spec }
        var r = spec
        if pieces.count == 1, let only = pieces.first {
            r.cuts = []
            r.trimStart = only.lowerBound
            let end = spec.trimEnd ?? spec.media.duration ?? only.upperBound
            r.trimEnd = only.upperBound >= end - 0.001 ? spec.trimEnd : only.upperBound
        } else if r.settings.codec == .copy {
            r.settings.codec = .h264
        }
        return r
    }

    /// The pieces kept when parts come out of the middle, or nil for a single range.
    static func splicedPieces(_ spec: JobSpec) -> [ClosedRange<Double>]? {
        guard !spec.cuts.isEmpty, let pieces = spec.pieces, pieces.count > 1 else { return nil }
        return pieces
    }

    /// `progress: false` leaves out the flags the app needs for its progress bar (for the copyable command).
    public static func arguments(_ spec: JobSpec, progress: Bool = true) -> [String] {
        let spec = resolved(spec)
        let s = spec.settings
        let gif = s.format == .gif
        let copy = isCopy(s)
        let speed = max(0.1, s.speed)
        let spliced = splicedPieces(spec)

        var a = ["-hide_banner", "-nostdin", "-y"]
        if progress { a += ["-loglevel", "error", "-nostats", "-progress", "pipe:1"] }

        if spliced == nil {
            let start = max(0, spec.trimStart)
            if start > 0 { a += ["-ss", num(start)] }
            if let end = spec.trimEnd, end > start { a += ["-t", num(end - start)] }
        }
        a += ["-i", spec.input.path]
        let keepAudio = !s.removeAudio && !gif && spec.media.hasAudio

        // Video filters
        var chain: [String] = []
        if !copy {
            if let c = spec.crop {
                // Fractions of the upright picture, with even sides
                chain.append("crop=w=trunc(iw*\(num(c.width))/2)*2:h=trunc(ih*\(num(c.height))/2)*2"
                             + ":x=trunc(iw*\(num(c.x))):y=trunc(ih*\(num(c.y)))")
            }
            if speed != 1 { chain.append("setpts=PTS/\(num(speed))") }
            if let fps = outputFPS(spec) { chain.append("fps=\(num(fps))") }
            if s.maxHeight > 0 {
                // Shrink to the chosen height (never enlarge), keeping both sides even
                chain.append("scale=-2:'trunc(min(ih,\(s.maxHeight))/2)*2':flags=lanczos")
            } else if !gif {
                // Odd sizes (e.g. a screen region) are rejected by H.264/HEVC, so pad by 1px
                chain.append("pad=ceil(iw/2)*2:ceil(ih/2)*2")
            }
        }
        let palette = "split[pa][pb];[pa]palettegen=stats_mode=diff[pp];[pb][pp]paletteuse=dither=sierra2_4a"

        if let pieces = spliced {
            // Cut each kept piece out, join them, then apply the usual filters to the result
            var graph: [String] = []
            var inputs = ""
            for (i, piece) in pieces.enumerated() {
                let range = "start=\(num(piece.lowerBound)):end=\(num(piece.upperBound))"
                graph.append("[0:v:0]trim=\(range),setpts=PTS-STARTPTS[v\(i)]")
                inputs += "[v\(i)]"
                if keepAudio {
                    graph.append("[0:a:0]atrim=\(range),asetpts=PTS-STARTPTS[a\(i)]")
                    inputs += "[a\(i)]"
                }
            }
            graph.append("\(inputs)concat=n=\(pieces.count):v=1:a=\(keepAudio ? 1 : 0)[vj]" + (keepAudio ? "[aj]" : ""))
            var video = chain
            if gif { video.append(palette) }
            graph.append("[vj]" + (video.isEmpty ? "null" : video.joined(separator: ",")) + "[vout]")
            if keepAudio {
                graph.append("[aj]" + (speed != 1 ? atempo(speed).joined(separator: ",") : "anull") + "[aout]")
            }
            a += ["-filter_complex", graph.joined(separator: ";"), "-map", "[vout]"]
            if keepAudio { a += ["-map", "[aout]"] }
        } else {
            a += ["-map", "0:v:0"]
            if keepAudio { a += ["-map", "0:a?"] }
            var graph = chain.joined(separator: ",")
            if gif { graph = graph.isEmpty ? palette : graph + "," + palette }
            if !graph.isEmpty { a += ["-vf", graph] }
        }

        // Video encoder
        if gif {
            a += ["-loop", "0"]
        } else {
            switch s.codec {
            case .copy:
                a += ["-c:v", "copy"]
            case .h264:
                a += ["-c:v", "libx264", "-crf", "\(s.crf)", "-preset", s.encoderSpeed.rawValue, "-pix_fmt", "yuv420p"]
            case .hevc:
                a += ["-c:v", "libx265", "-crf", "\(s.crf)", "-preset", s.encoderSpeed.rawValue,
                      "-pix_fmt", spec.media.is10Bit ? "yuv420p10le" : "yuv420p",
                      "-tag:v", "hvc1", "-x265-params", "log-level=error"]
            case .h264Hardware:
                a += ["-c:v", "h264_videotoolbox", "-q:v", "\(s.hardwareQuality)", "-pix_fmt", "yuv420p"]
            case .hevcHardware:
                a += ["-c:v", "hevc_videotoolbox", "-q:v", "\(s.hardwareQuality)", "-tag:v", "hvc1",
                      "-pix_fmt", spec.media.is10Bit ? "p010le" : "yuv420p"]
            }
            // Keep every frame with its original timing unless the frame rate is being set
            if !copy && outputFPS(spec) == nil { a += ["-fps_mode", "passthrough"] }
        }

        // Audio
        if keepAudio {
            if spliced != nil {
                a += ["-c:a", "aac", "-b:a", "192k"]
            } else if copy {
                a += (spec.media.audioIsAAC || s.format == .mov) ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
            } else if speed != 1 {
                a += ["-af", atempo(speed).joined(separator: ","), "-c:a", "aac", "-b:a", "192k"]
            } else if spec.media.audioIsAAC {
                a += ["-c:a", "copy"]
            } else {
                a += ["-c:a", "aac", "-b:a", "192k"]
            }
        } else {
            a += ["-an"]
        }

        // Metadata
        if s.stripMetadata {
            a += ["-map_metadata", "-1", "-map_chapters", "-1",
                  "-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact"]
        } else {
            a += ["-map_metadata", "0"]
        }

        if !gif { a += ["-movflags", "+faststart"] }
        a += splitArgs(s.extraArgs)
        a.append(spec.output.path)
        return a
    }

    /// The frame rate to force, or nil to keep the source's frame timing.
    /// Speeding up without this would multiply the frame rate (2× of 60 fps = 120 fps), so it
    /// keeps the original rate instead, capped at 60.
    public static func outputFPS(_ spec: JobSpec) -> Double? {
        let s = spec.settings
        if isCopy(s) { return nil }
        if s.fps > 0 { return Double(s.fps) }
        if s.format == .gif { return 15 }
        if s.speed > 1 { return min(60, (spec.media.frameRate ?? 60).rounded()) }
        return nil
    }

    /// atempo only takes 0.5–2.0 per step on older FFmpeg, so chain steps for bigger changes.
    public static func atempo(_ speed: Double) -> [String] {
        var left = speed, steps: [String] = []
        while left > 2 { steps.append("atempo=2"); left /= 2 }
        while left < 0.5 { steps.append("atempo=0.5"); left /= 0.5 }
        steps.append("atempo=\(num(left))")
        return steps
    }

    /// Length of the finished file, used for the progress bar.
    public static func expectedDuration(_ spec: JobSpec) -> Double? {
        let spec = resolved(spec)
        if let pieces = splicedPieces(spec) { return Timeline.length(pieces) / max(0.1, spec.settings.speed) }
        guard let end = spec.trimEnd ?? spec.media.duration else { return nil }
        let d = end - max(0, spec.trimStart)
        guard d > 0 else { return nil }
        return isCopy(spec.settings) ? d : d / max(0.1, spec.settings.speed)
    }

    public static func notes(_ spec: JobSpec) -> [String] {
        var n: [String] = []
        if isCopy(spec.settings), splicedPieces(spec) != nil {
            n.append("Removing parts from the middle needs a re-encode, so this uses H.264.")
        } else if isCopy(spec.settings), spec.crop != nil {
            n.append("Cropping needs a re-encode, so this uses H.264.")
        }
        let spec = resolved(spec)
        let s = spec.settings
        if isCopy(s) {
            if s.speed != 1 || s.maxHeight > 0 || s.fps > 0 {
                n.append("Copy mode can't change speed, resolution or frame rate. Pick an encoder to use those.")
            }
            if spec.trimStart > 0 {
                n.append("Copy mode cuts at the nearest keyframe, so the start can be slightly early.")
            }
        }
        if let problem = blockingProblem(spec) { n.append(problem) }
        return n
    }

    /// A problem that stops the conversion from running at all, or nil when it can run.
    public static func blockingProblem(_ spec: JobSpec) -> String? {
        if let end = spec.trimEnd, end <= spec.trimStart { return "The end of the trim must be after the start." }
        if !spec.cuts.isEmpty, spec.pieces?.isEmpty == true { return "Nothing is left once the removed parts are taken out." }
        return nil
    }

    public static func outputURL(for input: URL, settings s: ConversionSettings) -> URL {
        let folder = s.outputFolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? input.deletingLastPathComponent()
        let base = input.deletingPathExtension().lastPathComponent + s.suffix
        return uniqueURL(folder.appendingPathComponent(base).appendingPathExtension(s.format.rawValue), avoiding: input)
    }

    /// `url`, or "name 2.ext", "name 3.ext"… so an existing file (or the source) is never overwritten.
    public static func uniqueURL(_ url: URL, avoiding source: URL? = nil) -> URL {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        // Compare case-insensitively so "Clip.MOV" -> "Clip.mov" never lands on the source
        let sourcePath = source?.standardizedFileURL.path.lowercased()
        var candidate = url
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path)
                || candidate.standardizedFileURL.path.lowercased() == sourcePath {
            candidate = folder.appendingPathComponent("\(base) \(n)")
            if !ext.isEmpty { candidate = candidate.appendingPathExtension(ext) }
            n += 1
        }
        return candidate
    }

    /// Reads a command edited by hand ("ffmpeg -i in.mov … out.mp4") into FFmpeg's arguments and its output file.
    /// The leading `ffmpeg` and backslash line breaks are optional. Returns nil when it can't be run.
    public static func parseCommand(_ command: String) -> (arguments: [String], output: URL)? {
        let joined = command.replacingOccurrences(of: "\\\n", with: " ")
        var args = splitArgs(joined)
        if let first = args.first, first == "ffmpeg" || first.hasSuffix("/ffmpeg") { args.removeFirst() }
        guard args.count >= 3, args.contains("-i"), let last = args.last, !last.hasPrefix("-") else { return nil }
        let output = URL(fileURLWithPath: (last as NSString).expandingTildeInPath)
        args.removeLast()
        return (args, output)
    }

    /// Splits "-tune film -metadata title='My clip'" into arguments, honouring quotes.
    public static func splitArgs(_ text: String) -> [String] {
        var out: [String] = [], cur = "", quote: Character? = nil, started = false
        for ch in text {
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch; started = true
            } else if ch.isWhitespace {
                if started { out.append(cur); cur = ""; started = false }
            } else {
                cur.append(ch); started = true
            }
        }
        if started { out.append(cur) }
        return out
    }

    public static func shellQuote(_ s: String) -> String {
        let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=+,@%")
        if !s.isEmpty && s.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func commandLine(_ spec: JobSpec) -> String {
        (["ffmpeg"] + arguments(spec, progress: false)).map(shellQuote).joined(separator: " ")
    }
}
