import Foundation

public enum OutputFormat: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case mp4, mov, gif
    public var id: String { rawValue }
    public var label: String { rawValue.uppercased() }
}

public enum VideoCodec: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case h264, hevc, h264Hardware, hevcHardware, copy
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC (H.265)"
        case .h264Hardware: return "H.264 · Hardware"
        case .hevcHardware: return "HEVC · Hardware"
        case .copy: return "Copy (no re-encode)"
        }
    }
    public var isHardware: Bool { self == .h264Hardware || self == .hevcHardware }
    public var usesCRF: Bool { self == .h264 || self == .hevc }
}

public enum EncoderSpeed: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case ultrafast, superfast, veryfast, faster, fast, medium, slow, slower, veryslow
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .ultrafast: return "Ultra Fast"
        case .superfast: return "Super Fast"
        case .veryfast: return "Very Fast"
        case .veryslow: return "Very Slow"
        default: return rawValue.capitalized
        }
    }
}

/// Everything a preset remembers. Trim points are per file, so they live on the job instead.
public struct ConversionSettings: Codable, Hashable, Sendable {
    public var format: OutputFormat = .mp4
    public var codec: VideoCodec = .h264
    public var crf: Int = 20
    public var hardwareQuality: Int = 65
    public var encoderSpeed: EncoderSpeed = .medium
    public var speed: Double = 1
    public var removeAudio: Bool = false
    public var stripMetadata: Bool = false
    public var maxHeight: Int = 0          // 0 = keep original
    public var fps: Int = 0                // 0 = keep original
    public var extraArgs: String = ""
    public var suffix: String = ""
    public var outputFolder: String? = nil // nil = next to the original
    public var trashOriginal: Bool = false

    public init() {}

    // Missing keys fall back to defaults, so presets saved by an older version keep loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ConversionSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        format = v(.format, d.format)
        codec = v(.codec, d.codec)
        crf = v(.crf, d.crf)
        hardwareQuality = v(.hardwareQuality, d.hardwareQuality)
        encoderSpeed = v(.encoderSpeed, d.encoderSpeed)
        speed = v(.speed, d.speed)
        removeAudio = v(.removeAudio, d.removeAudio)
        stripMetadata = v(.stripMetadata, d.stripMetadata)
        maxHeight = v(.maxHeight, d.maxHeight)
        fps = v(.fps, d.fps)
        extraArgs = v(.extraArgs, d.extraArgs)
        suffix = v(.suffix, d.suffix)
        outputFolder = try? c.decodeIfPresent(String.self, forKey: .outputFolder)
        trashOriginal = v(.trashOriginal, d.trashOriginal)
    }
}

public struct Preset: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var settings: ConversionSettings

    public init(id: UUID, name: String, settings: ConversionSettings) {
        self.id = id
        self.name = name
        self.settings = settings
    }
}

extension Preset {
    private static func make(_ n: Int, _ name: String, _ change: (inout ConversionSettings) -> Void) -> Preset {
        var s = ConversionSettings()
        change(&s)
        return Preset(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!, name: name, settings: s)
    }

    public static let builtIns: [Preset] = [
        make(1, "High quality MP4") { $0.crf = 18 },
        make(2, "Small for sharing") { $0.crf = 26; $0.maxHeight = 1080 },
        make(3, "Fast (hardware HEVC)") { $0.codec = .hevcHardware; $0.hardwareQuality = 65 },
        make(4, "2× speed, no audio") {
            $0.crf = 20; $0.speed = 2; $0.removeAudio = true; $0.stripMetadata = true; $0.suffix = " (2x)"
        },
        make(5, "GIF") { $0.format = .gif; $0.maxHeight = 720; $0.fps = 15 },
        make(6, "Remux only (no re-encode)") { $0.codec = .copy },
    ]

    public var isBuiltIn: Bool { Preset.builtIns.contains { $0.id == id } }
}

public struct MediaInfo: Hashable, Sendable {
    public var duration: Double?
    public var width: Int?
    public var height: Int?
    public var frameRate: Double?
    public var hasAudio: Bool
    public var audioIsAAC: Bool
    public var is10Bit: Bool

    public init(duration: Double? = nil, width: Int? = nil, height: Int? = nil, frameRate: Double? = nil,
                hasAudio: Bool = true, audioIsAAC: Bool = false, is10Bit: Bool = false) {
        self.duration = duration
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.hasAudio = hasAudio
        self.audioIsAAC = audioIsAAC
        self.is10Bit = is10Bit
    }
}

public enum TimeFormat {
    public static func string(_ t: Double) -> String {
        let t = max(0, (t * 10).rounded() / 10)
        let whole = Int(t)
        let h = whole / 3600, m = whole / 60 % 60
        let s = t - Double(whole / 60 * 60)
        return h > 0 ? String(format: "%d:%02d:%04.1f", h, m, s) : String(format: "%d:%04.1f", m, s)
    }

    /// To the millisecond, for frame-accurate work: "1:05.433", "1:02:05.000".
    public static func precise(_ t: Double) -> String {
        let ms = Int((max(0, t) * 1000).rounded())
        let h = ms / 3_600_000, m = ms / 60_000 % 60, s = ms / 1000 % 60, rest = ms % 1000
        return h > 0 ? String(format: "%d:%02d:%02d.%03d", h, m, s, rest) : String(format: "%d:%02d.%03d", m, s, rest)
    }

    /// Short form for badges: "0:42", "12:05", "1:02:05".
    public static func short(_ t: Double) -> String {
        let whole = Int(max(0, t).rounded())
        let h = whole / 3600, m = whole / 60 % 60, s = whole % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Accepts "75", "1:15", "1:15.5" or "0:01:15".
    public static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total = 0.0
        for p in parts {
            guard let n = Double(p), n >= 0 else { return nil }
            total = total * 60 + n
        }
        return total
    }
}

/// A part of the video to leave out, in seconds of the original.
public struct Cut: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double, id: UUID = UUID()) {
        self.id = id
        self.start = start
        self.end = end
    }

    public var length: Double { max(0, end - start) }
}

/// The parts of a video that are kept: the trimmed range, minus the parts removed from it.
public enum Timeline {
    /// The kept pieces in order. Overlapping removed parts merge, and slivers under 0.05 s are dropped.
    public static func kept(start: Double, end: Double, cuts: [Cut]) -> [ClosedRange<Double>] {
        guard end > start else { return [] }
        var pieces: [ClosedRange<Double>] = [start...end]
        for cut in cuts where cut.end > cut.start {
            pieces = pieces.flatMap { piece -> [ClosedRange<Double>] in
                if cut.end <= piece.lowerBound || cut.start >= piece.upperBound { return [piece] }
                var left: [ClosedRange<Double>] = []
                if cut.start > piece.lowerBound { left.append(piece.lowerBound...cut.start) }
                if cut.end < piece.upperBound { left.append(cut.end...piece.upperBound) }
                return left
            }
        }
        return pieces.filter { $0.upperBound - $0.lowerBound >= 0.05 }
    }

    public static func length(_ pieces: [ClosedRange<Double>]) -> Double {
        pieces.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
    }

    /// The time in the original for a time on the kept timeline (0 ... length).
    public static func sourceTime(_ t: Double, in pieces: [ClosedRange<Double>]) -> Double {
        var left = max(0, t)
        for piece in pieces {
            let length = piece.upperBound - piece.lowerBound
            if left <= length { return piece.lowerBound + left }
            left -= length
        }
        return pieces.last?.upperBound ?? t
    }

    /// The removed part containing `t`, if any.
    public static func cut(at t: Double, in cuts: [Cut]) -> Cut? {
        cuts.first { t >= $0.start && t < $0.end }
    }
}

/// How times are shown and typed: as a time, a frame number, or a timecode (hh:mm:ss:ff).
public enum TimeUnit: String, CaseIterable, Identifiable, Codable, Sendable {
    case time, frames, timecode
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .time: return "Time"
        case .frames: return "Frames"
        case .timecode: return "Timecode"
        }
    }
}

/// Frame numbers and timecodes at a video's frame rate. Frame 0 starts at 0 s.
public struct FrameClock: Hashable, Sendable {
    public let fps: Double

    public init(fps: Double?) {
        self.fps = (fps ?? 0) > 0 ? fps! : 30
    }

    /// The frame showing at time `t`.
    public func frame(at t: Double) -> Int { Int((max(0, t) * fps + 1e-6).rounded(.down)) }

    /// The time frame `n` starts.
    public func time(ofFrame n: Int) -> Double { Double(max(0, n)) / fps }

    /// "00:01:05:12": hours, minutes, seconds and the frame within the second.
    public func timecode(_ t: Double) -> String {
        let perSecond = max(1, Int(fps.rounded()))
        let n = frame(at: t)
        let seconds = n / perSecond
        return String(format: "%02d:%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60, n % perSecond)
    }

    public func format(_ t: Double, _ unit: TimeUnit) -> String {
        switch unit {
        case .time: return TimeFormat.precise(t)
        case .frames: return "\(frame(at: t))"
        case .timecode: return timecode(t)
        }
    }

    /// Reads what was typed in that unit. Times accept "75", "1:15.5" or "0:01:15";
    /// timecodes "05:13" (seconds and frames) up to "00:00:05:13".
    public func parse(_ text: String, _ unit: TimeUnit) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        switch unit {
        case .time:
            return TimeFormat.parse(text)
        case .frames:
            guard let n = Int(text), n >= 0 else { return nil }
            return time(ofFrame: n)
        case .timecode:
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard (2...4).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
            let values = parts.map { $0! }
            let frames = values.last!
            let seconds = values.dropLast().reduce(0) { $0 * 60 + $1 }
            return time(ofFrame: seconds * max(1, Int(fps.rounded())) + frames)
        }
    }
}

/// The part of the picture to keep, as fractions (0...1) of the upright frame, from the top left.
public struct CropRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = CropRect(x: 0, y: 0, width: 1, height: 1)
    public static let minimumSize = 0.05

    /// Whether it keeps (almost) the whole picture.
    public var isFull: Bool { x < 0.001 && y < 0.001 && width > 0.999 && height > 0.999 }

    /// Kept inside the frame and no smaller than the minimum.
    public var clamped: CropRect {
        let w = min(1, max(Self.minimumSize, width)), h = min(1, max(Self.minimumSize, height))
        return CropRect(x: min(max(0, x), 1 - w), y: min(max(0, y), 1 - h), width: w, height: h)
    }

    /// The largest centered crop with this aspect ratio (width ÷ height, in pixels) for a picture of `size`.
    public static func centered(aspect: Double, in size: (width: Double, height: Double)) -> CropRect {
        guard aspect > 0, size.width > 0, size.height > 0 else { return .full }
        var w = 1.0, h = (size.width / aspect) / size.height
        if h > 1 { h = 1; w = (size.height * aspect) / size.width }
        return CropRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    /// The crop in pixels for a picture of that size, with even sides as video encoders need.
    public func pixels(width W: Int, height H: Int) -> (x: Int, y: Int, width: Int, height: Int) {
        let w = max(2, Int(Double(W) * width / 2) * 2), h = max(2, Int(Double(H) * height / 2) * 2)
        let px = min(max(0, Int(Double(W) * x)), W - w), py = min(max(0, Int(Double(H) * y)), H - h)
        return (px, py, w, h)
    }
}
