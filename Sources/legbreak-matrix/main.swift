// Prints the FFmpeg arguments for many option combinations as TSV, so scripts/run-matrix.py can run
// them against real clips (made by scripts/make-test-clips.sh) and check the results.
//   swift run legbreak-matrix > matrix.tsv
// Each line: CASE <TAB> name <TAB> input-key <TAB> expected-seconds <TAB> json args
import Foundation
import LegbreakCore

struct Case {
    let name: String
    let input: String
    let start: Double
    let end: Double?
    let media: MediaInfo
    var cuts: [Cut] = []
    var crop: CropRect? = nil
    let change: (inout ConversionSettings) -> Void
}

let aac = MediaInfo(duration: 6, width: 601, height: 401, frameRate: 60, hasAudio: true, audioIsAAC: true, is10Bit: false)
var pcm = aac; pcm.audioIsAAC = false
let hdr = MediaInfo(duration: 4, width: 640, height: 360, frameRate: 30, hasAudio: false, audioIsAAC: false, is10Bit: true)
var silent = aac; silent.hasAudio = false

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
    // Parts removed from the middle
    Case(name: "cut-middle", input: "aac", start: 0, end: nil, media: aac, cuts: [Cut(start: 1.5, end: 3)]) { _ in },
    Case(name: "cut-two+trim+speed2", input: "aac", start: 0.5, end: 5.5, media: aac,
         cuts: [Cut(start: 1, end: 2), Cut(start: 3.5, end: 4.5)]) { $0.speed = 2 },
    Case(name: "cut-copy-reencodes", input: "aac", start: 0, end: nil, media: aac, cuts: [Cut(start: 2, end: 3)]) { $0.codec = .copy },
    Case(name: "cut-edge-is-trim", input: "aac", start: 0, end: nil, media: aac, cuts: [Cut(start: 0, end: 1)]) { _ in },
    Case(name: "cut-gif", input: "aac", start: 0, end: 4, media: aac, cuts: [Cut(start: 1, end: 2)]) { $0.format = .gif; $0.maxHeight = 240 },
    Case(name: "cut-silent-source", input: "silent", start: 0, end: nil, media: silent, cuts: [Cut(start: 2, end: 4)]) { _ in },
    Case(name: "crop-half", input: "aac", start: 0, end: nil, media: aac, crop: CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)) { _ in },
    Case(name: "crop-half-copy-reencodes", input: "aac", start: 0, end: nil, media: aac,
         crop: CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)) { $0.codec = .copy },
    Case(name: "crop-half+cut+gif", input: "aac", start: 0, end: 4, media: aac, cuts: [Cut(start: 1, end: 2)],
         crop: CropRect(x: 0, y: 0, width: 0.5, height: 0.5)) { $0.format = .gif },
    Case(name: "cut-noaudio-hevc", input: "aac", start: 0, end: nil, media: aac, cuts: [Cut(start: 1, end: 2)]) {
        $0.removeAudio = true; $0.codec = .hevc
    },
]
for p in Preset.builtIns {
    cases.append(Case(name: "preset: \(p.name)", input: "aac", start: 0, end: nil, media: aac) { $0 = p.settings })
}

for c in cases {
    var settings = ConversionSettings()
    c.change(&settings)
    let ext = settings.format.rawValue
    let spec = JobSpec(input: URL(fileURLWithPath: "/IN/\(c.input).mov"), output: URL(fileURLWithPath: "/OUT/out.\(ext)"),
                       settings: settings, trimStart: c.start, trimEnd: c.end, media: c.media, cuts: c.cuts, crop: c.crop)
    let args = FFmpegCommand.arguments(spec)
    let json = String(data: try! JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
    let expected = FFmpegCommand.expectedDuration(spec).map { String($0) } ?? "-"
    print("CASE\t\(c.name)\t\(c.input)\t\(expected)\t\(json)")
}
