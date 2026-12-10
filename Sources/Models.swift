import Foundation

enum OutputFormat: String, Codable, CaseIterable, Identifiable, Hashable {
    case mp4, mov, gif
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
}

enum VideoCodec: String, Codable, CaseIterable, Identifiable, Hashable {
    case h264, hevc, h264Hardware, hevcHardware, copy
    var id: String { rawValue }
    var label: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC (H.265)"
        case .h264Hardware: return "H.264 · Hardware"
        case .hevcHardware: return "HEVC · Hardware"
        case .copy: return "Copy (no re-encode)"
        }
    }
    var isHardware: Bool { self == .h264Hardware || self == .hevcHardware }
    var usesCRF: Bool { self == .h264 || self == .hevc }
}

enum EncoderSpeed: String, Codable, CaseIterable, Identifiable, Hashable {
    case ultrafast, superfast, veryfast, faster, fast, medium, slow, slower, veryslow
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Everything a preset remembers. Trim points are per file, so they live on the job instead.
struct ConversionSettings: Codable, Hashable {
    var format: OutputFormat = .mp4
    var codec: VideoCodec = .h264
    var crf: Int = 20
    var hardwareQuality: Int = 65
    var encoderSpeed: EncoderSpeed = .medium
    var speed: Double = 1
    var removeAudio: Bool = false
    var stripMetadata: Bool = false
    var maxHeight: Int = 0          // 0 = keep original
    var fps: Int = 0                // 0 = keep original
    var extraArgs: String = ""
    var suffix: String = ""
    var outputFolder: String? = nil // nil = next to the original
    var trashOriginal: Bool = false

    init() {}

    // Missing keys fall back to defaults, so presets saved by an older version keep loading.
    init(from decoder: Decoder) throws {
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

struct Preset: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var settings: ConversionSettings
}

extension Preset {
    private static func make(_ n: Int, _ name: String, _ change: (inout ConversionSettings) -> Void) -> Preset {
        var s = ConversionSettings()
        change(&s)
        return Preset(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!, name: name, settings: s)
    }

    static let builtIns: [Preset] = [
        make(1, "High quality MP4") { $0.crf = 18 },
        make(2, "Small for sharing") { $0.crf = 26; $0.maxHeight = 1080 },
        make(3, "Fast (hardware HEVC)") { $0.codec = .hevcHardware; $0.hardwareQuality = 65 },
        make(4, "2× speed, no audio") {
            $0.crf = 20; $0.speed = 2; $0.removeAudio = true; $0.stripMetadata = true; $0.suffix = " (2x)"
        },
        make(5, "GIF") { $0.format = .gif; $0.maxHeight = 720; $0.fps = 15 },
        make(6, "Remux only (no re-encode)") { $0.codec = .copy },
    ]

    var isBuiltIn: Bool { Preset.builtIns.contains { $0.id == id } }
}

struct MediaInfo: Hashable {
    var duration: Double? = nil
    var width: Int? = nil
    var height: Int? = nil
    var frameRate: Double? = nil
    var hasAudio: Bool = true
    var audioIsAAC: Bool = false
    var is10Bit: Bool = false
}

enum TimeFormat {
    static func string(_ t: Double) -> String {
        let t = max(0, (t * 10).rounded() / 10)
        let whole = Int(t)
        let h = whole / 3600, m = whole / 60 % 60
        let s = t - Double(whole / 60 * 60)
        return h > 0 ? String(format: "%d:%02d:%04.1f", h, m, s) : String(format: "%d:%04.1f", m, s)
    }

    /// Accepts "75", "1:15", "1:15.5" or "0:01:15".
    static func parse(_ text: String) -> Double? {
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
