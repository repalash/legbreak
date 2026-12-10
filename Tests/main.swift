// Test harness: unit checks, plus the FFmpeg arguments for many option combinations
// (printed as TSV so they can be run against real clips).
// Build: swiftc -swift-version 5 Sources/Models.swift Sources/FFmpegCommand.swift Tests/main.swift
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("UNIT FAIL: \(what)") }
}

// TimeFormat
check(TimeFormat.parse("75") == 75, "parse seconds")
check(TimeFormat.parse("1:15.5") == 75.5, "parse m:ss.s")
check(TimeFormat.parse("0:01:15") == 75, "parse h:mm:ss")
check(TimeFormat.parse("abc") == nil && TimeFormat.parse("1::2") == nil && TimeFormat.parse("-3") == nil, "reject junk")
check(TimeFormat.string(75.5) == "1:15.5", "format \(TimeFormat.string(75.5))")
check(TimeFormat.string(3725) == "1:02:05.0", "format hours \(TimeFormat.string(3725))")
check(TimeFormat.string(59.96) == "1:00.0", "format rounding \(TimeFormat.string(59.96))")

// splitArgs
check(FFmpegCommand.splitArgs("-tune animation -metadata title='My clip'") == ["-tune", "animation", "-metadata", "title=My clip"], "split quotes")
check(FFmpegCommand.splitArgs("  -a   \"\" b ") == ["-a", "", "b"], "split empty quoted")
check(FFmpegCommand.splitArgs("") == [], "split empty")

// atempo
check(FFmpegCommand.atempo(4) == ["atempo=2", "atempo=2"], "atempo 4 \(FFmpegCommand.atempo(4))")
check(FFmpegCommand.atempo(3) == ["atempo=2", "atempo=1.5"], "atempo 3")
check(FFmpegCommand.atempo(0.25) == ["atempo=0.5", "atempo=0.5"], "atempo 0.25 \(FFmpegCommand.atempo(0.25))")

// Settings decode from an older/partial preset
let partial = #"{"format":"gif","crf":30}"#.data(using: .utf8)!
if let s = try? JSONDecoder().decode(ConversionSettings.self, from: partial) {
    check(s.format == .gif && s.crf == 30 && s.codec == .h264 && s.speed == 1 && s.outputFolder == nil, "partial decode")
} else { check(false, "partial decode threw") }
let roundTrip = try! JSONDecoder().decode([Preset].self, from: JSONEncoder().encode(Preset.builtIns))
check(roundTrip == Preset.builtIns, "preset round trip")

// outputURL: never overwrite, never collide with the source (case-insensitive too)
let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qc-test-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
let src = tmp.appendingPathComponent("Clip.MOV")
_ = FileManager.default.createFile(atPath: src.path, contents: Data())
var s = ConversionSettings()
check(FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent == "Clip.mp4", "mp4 next to mov")
s.format = .mov
check(FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent == "Clip 2.mov", "mov->mov avoids source: \(FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent)")
s.format = .mp4
_ = FileManager.default.createFile(atPath: tmp.appendingPathComponent("Clip.mp4").path, contents: Data())
check(FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent == "Clip 2.mp4", "existing mp4 kept")
s.suffix = " (2x)"; s.outputFolder = tmp.appendingPathComponent("out").path
check(FFmpegCommand.outputURL(for: src, settings: s).path == tmp.appendingPathComponent("out/Clip (2x).mp4").path, "suffix + folder")
try? FileManager.default.removeItem(at: tmp)

// expectedDuration
var media = MediaInfo(duration: 6, width: 601, height: 401, frameRate: 60, hasAudio: true, audioIsAAC: true, is10Bit: false)
var spec = JobSpec(input: URL(fileURLWithPath: "/x/in.mov"), output: URL(fileURLWithPath: "/x/out.mp4"), settings: ConversionSettings(), media: media)
spec.trimStart = 1; spec.trimEnd = 5; spec.settings.speed = 2
check(FFmpegCommand.expectedDuration(spec) == 2, "expected duration with trim+speed")
spec.settings.codec = .copy
check(FFmpegCommand.expectedDuration(spec) == 4, "copy ignores speed")
check(!FFmpegCommand.notes(spec).isEmpty, "copy+speed note")

print("UNIT \(failures == 0 ? "OK" : "FAILED \(failures)")")

// ---- Command matrix: name <TAB> input-key <TAB> expected-seconds <TAB> json args
struct Case { let name: String; let input: String; let start: Double; let end: Double?; let media: MediaInfo; let change: (inout ConversionSettings) -> Void }
let aac = media
var pcm = media; pcm.audioIsAAC = false
var hdr = MediaInfo(duration: 4, width: 640, height: 360, frameRate: 30, hasAudio: false, audioIsAAC: false, is10Bit: true)
var silent = media; silent.hasAudio = false

var cases: [Case] = [
    Case(name: "default", input: "aac", start: 0, end: nil, media: aac) { _ in },
    Case(name: "trim+speed2+audio", input: "aac", start: 1.5, end: 4.5, media: aac) { $0.speed = 2 },
    Case(name: "speed0.5", input: "aac", start: 0, end: 3, media: aac) { $0.speed = 0.5 },
    Case(name: "speed3", input: "aac", start: 0, end: nil, media: aac) { $0.speed = 3 },
    Case(name: "speed4-noaudio-strip", input: "aac", start: 0, end: nil, media: aac) { $0.speed = 4; $0.removeAudio = true; $0.stripMetadata = true },
    Case(name: "hevc-10bit", input: "hdr", start: 0, end: nil, media: hdr) { $0.codec = .hevc; $0.crf = 24 },
    Case(name: "hevc-8bit", input: "aac", start: 0, end: nil, media: aac) { $0.codec = .hevc },
    Case(name: "copy-trim", input: "aac", start: 2, end: 5, media: aac) { $0.codec = .copy },
    Case(name: "copy-pcm-to-mp4", input: "pcm", start: 0, end: nil, media: pcm) { $0.codec = .copy },
    Case(name: "copy-pcm-to-mov", input: "pcm", start: 0, end: nil, media: pcm) { $0.codec = .copy; $0.format = .mov },
    Case(name: "pcm-reencode", input: "pcm", start: 0, end: nil, media: pcm) { _ in },
    Case(name: "scale360", input: "aac", start: 0, end: nil, media: aac) { $0.maxHeight = 360 },
    Case(name: "scale1080-noupscale", input: "aac", start: 0, end: nil, media: aac) { $0.maxHeight = 1080 },
    Case(name: "fps30", input: "aac", start: 0, end: nil, media: aac) { $0.fps = 30 },
    Case(name: "extra-args", input: "aac", start: 0, end: nil, media: aac) { $0.extraArgs = "-tune animation -metadata title='My clip'" },
    Case(name: "gif-trim", input: "aac", start: 1, end: 3, media: aac) { $0.format = .gif; $0.maxHeight = 360 },
    Case(name: "gif-speed2", input: "aac", start: 0, end: nil, media: aac) { $0.format = .gif; $0.speed = 2 },
    Case(name: "mov-out", input: "aac", start: 0, end: nil, media: aac) { $0.format = .mov },
    Case(name: "silent-source", input: "silent", start: 0, end: nil, media: silent) { $0.speed = 1.5 },
    Case(name: "fast-preset", input: "aac", start: 0, end: nil, media: aac) { $0.encoderSpeed = .ultrafast; $0.crf = 28 },
]
for p in Preset.builtIns {
    cases.append(Case(name: "preset: \(p.name)", input: "aac", start: 0, end: nil, media: aac) { $0 = p.settings })
}

for c in cases {
    var settings = ConversionSettings()
    c.change(&settings)
    let ext = settings.format.rawValue
    let sp = JobSpec(input: URL(fileURLWithPath: "/IN/\(c.input).mov"), output: URL(fileURLWithPath: "/OUT/out.\(ext)"),
                     settings: settings, trimStart: c.start, trimEnd: c.end, media: c.media)
    let args = FFmpegCommand.arguments(sp)
    let json = String(data: try! JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
    let expected = FFmpegCommand.expectedDuration(sp).map { String($0) } ?? "-"
    print("CASE\t\(c.name)\t\(c.input)\t\(expected)\t\(json)")
}
