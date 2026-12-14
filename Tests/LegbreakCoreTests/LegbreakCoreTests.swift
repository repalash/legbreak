import XCTest
@testable import LegbreakCore

final class TimeFormatTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(TimeFormat.parse("75"), 75)
        XCTAssertEqual(TimeFormat.parse("1:15.5"), 75.5)
        XCTAssertEqual(TimeFormat.parse("0:01:15"), 75)
        XCTAssertNil(TimeFormat.parse("abc"))
        XCTAssertNil(TimeFormat.parse("1::2"))
        XCTAssertNil(TimeFormat.parse("-3"))
    }

    func testFormat() {
        XCTAssertEqual(TimeFormat.string(75.5), "1:15.5")
        XCTAssertEqual(TimeFormat.string(3725), "1:02:05.0")
        XCTAssertEqual(TimeFormat.string(59.96), "1:00.0")
        XCTAssertEqual(TimeFormat.short(42.4), "0:42")
        XCTAssertEqual(TimeFormat.short(3725), "1:02:05")
    }
}

final class FFmpegCommandTests: XCTestCase {
    func testSplitArgs() {
        XCTAssertEqual(FFmpegCommand.splitArgs("-tune animation -metadata title='My clip'"),
                       ["-tune", "animation", "-metadata", "title=My clip"])
        XCTAssertEqual(FFmpegCommand.splitArgs("  -a   \"\" b "), ["-a", "", "b"])
        XCTAssertEqual(FFmpegCommand.splitArgs(""), [])
    }

    func testAtempoChainsSteps() {
        XCTAssertEqual(FFmpegCommand.atempo(4), ["atempo=2", "atempo=2"])
        XCTAssertEqual(FFmpegCommand.atempo(3), ["atempo=2", "atempo=1.5"])
        XCTAssertEqual(FFmpegCommand.atempo(0.25), ["atempo=0.5", "atempo=0.5"])
    }

    func testShellQuote() {
        XCTAssertEqual(FFmpegCommand.shellQuote("-crf"), "-crf")
        XCTAssertEqual(FFmpegCommand.shellQuote("My Clip.mov"), "'My Clip.mov'")
        XCTAssertEqual(FFmpegCommand.shellQuote("it's"), "'it'\\''s'")
    }

    func testOutputURLNeverOverwritesOrHitsSource() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("legbreak-test-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let src = tmp.appendingPathComponent("Clip.MOV")
        fm.createFile(atPath: src.path, contents: Data())

        var s = ConversionSettings()
        XCTAssertEqual(FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent, "Clip.mp4")
        s.format = .mov
        // Case-insensitive file systems would make Clip.mov the source itself
        let mov = FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent
        XCTAssertTrue(mov == "Clip 2.mov" || mov == "Clip.mov", mov)
        XCTAssertNotEqual(FFmpegCommand.outputURL(for: src, settings: s).path.lowercased(), src.path.lowercased())
        s.format = .mp4
        fm.createFile(atPath: tmp.appendingPathComponent("Clip.mp4").path, contents: Data())
        XCTAssertEqual(FFmpegCommand.outputURL(for: src, settings: s).lastPathComponent, "Clip 2.mp4")
        s.suffix = " (2x)"
        s.outputFolder = tmp.appendingPathComponent("out").path
        XCTAssertEqual(FFmpegCommand.outputURL(for: src, settings: s).path,
                       tmp.appendingPathComponent("out/Clip (2x).mp4").path)
    }

    private var media: MediaInfo {
        MediaInfo(duration: 6, width: 601, height: 401, frameRate: 60, hasAudio: true, audioIsAAC: true)
    }

    func testExpectedDurationAndNotes() {
        var spec = JobSpec(input: URL(fileURLWithPath: "/x/in.mov"), output: URL(fileURLWithPath: "/x/out.mp4"),
                           settings: ConversionSettings(), media: media)
        spec.trimStart = 1; spec.trimEnd = 5; spec.settings.speed = 2
        XCTAssertEqual(FFmpegCommand.expectedDuration(spec), 2)
        spec.settings.codec = .copy
        XCTAssertEqual(FFmpegCommand.expectedDuration(spec), 4, "copy ignores speed")
        XCTAssertFalse(FFmpegCommand.notes(spec).isEmpty)
        XCTAssertNil(FFmpegCommand.blockingProblem(spec))
        spec.trimEnd = 0.5
        XCTAssertNotNil(FFmpegCommand.blockingProblem(spec))
    }

    func testDefaultArguments() {
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: ConversionSettings(), media: media)
        let a = FFmpegCommand.arguments(spec)
        XCTAssertEqual(a.last, "/out/a.mp4")
        XCTAssertTrue(a.contains("libx264"))
        XCTAssertTrue(a.joined(separator: " ").contains("-progress pipe:1"))
        XCTAssertTrue(a.contains("pad=ceil(iw/2)*2:ceil(ih/2)*2"), "odd sizes are padded")
        XCTAssertFalse(FFmpegCommand.commandLine(spec).contains("-progress"), "copyable command has no progress flags")
    }

    func testSpeedUpCapsFrameRate() {
        var settings = ConversionSettings(); settings.speed = 2
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: settings, media: media)
        XCTAssertEqual(FFmpegCommand.outputFPS(spec), 60)
        let a = FFmpegCommand.arguments(spec)
        XCTAssertTrue(a.contains("setpts=PTS/2,fps=60,pad=ceil(iw/2)*2:ceil(ih/2)*2"))
        XCTAssertTrue(a.contains("atempo=2"))
    }
}

final class CustomCommandTests: XCTestCase {
    func testParsesGeneratedCommand() throws {
        var settings = ConversionSettings(); settings.speed = 2
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/My Clip.mov"), output: URL(fileURLWithPath: "/out/My Clip.mp4"),
                           settings: settings, media: MediaInfo(duration: 4, frameRate: 30, audioIsAAC: true))
        let parsed = try XCTUnwrap(FFmpegCommand.parseCommand(FFmpegCommand.commandLine(spec)))
        XCTAssertEqual(parsed.output.path, "/out/My Clip.mp4")
        XCTAssertEqual(parsed.arguments, Array(FFmpegCommand.arguments(spec, progress: false).dropLast()))
    }

    func testAcceptsLineBreaksAndNoFFmpegPrefix() throws {
        let parsed = try XCTUnwrap(FFmpegCommand.parseCommand("-ss 2 -i \"/a b/in.mov\" \\\n  -c:v libx264 ~/out.mp4"))
        XCTAssertEqual(parsed.arguments, ["-ss", "2", "-i", "/a b/in.mov", "-c:v", "libx264"])
        XCTAssertTrue(parsed.output.path.hasSuffix("/out.mp4") && !parsed.output.path.contains("~"))
    }

    func testRejectsUnrunnableCommands() {
        XCTAssertNil(FFmpegCommand.parseCommand(""))
        XCTAssertNil(FFmpegCommand.parseCommand("ffmpeg -version"))
        XCTAssertNil(FFmpegCommand.parseCommand("ffmpeg -i in.mov -y"))
    }

    func testUniqueURL() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("legbreak-u-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let a = tmp.appendingPathComponent("a.mp4")
        XCTAssertEqual(FFmpegCommand.uniqueURL(a), a)
        fm.createFile(atPath: a.path, contents: Data())
        XCTAssertEqual(FFmpegCommand.uniqueURL(a).lastPathComponent, "a 2.mp4")
    }
}

final class RemovedPartsTests: XCTestCase {
    private let media = MediaInfo(duration: 10, width: 640, height: 360, frameRate: 30, hasAudio: true, audioIsAAC: true)

    func testKeptPieces() {
        let cuts = [Cut(start: 2, end: 3), Cut(start: 5, end: 6)]
        XCTAssertEqual(Timeline.kept(start: 0, end: 10, cuts: cuts), [0...2, 3...5, 6...10])
        // Overlapping parts merge, parts outside the trim don't matter
        XCTAssertEqual(Timeline.kept(start: 1, end: 9, cuts: [Cut(start: 2, end: 4), Cut(start: 3, end: 5), Cut(start: 9.5, end: 12)]),
                       [1...2, 5...9])
        XCTAssertEqual(Timeline.kept(start: 0, end: 4, cuts: [Cut(start: 0, end: 4)]), [])
        XCTAssertEqual(Timeline.length([0...2, 3...5]), 4)
        XCTAssertEqual(Timeline.sourceTime(2.5, in: [0...2, 3...5]), 3.5)
        XCTAssertEqual(Timeline.cut(at: 2.5, in: cuts)?.start, 2)
        XCTAssertNil(Timeline.cut(at: 4, in: cuts))
    }

    func testMiddleCutsSpliceWithFilters() {
        var settings = ConversionSettings(); settings.speed = 2
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: settings, trimStart: 1, trimEnd: 9, media: media,
                           cuts: [Cut(start: 3, end: 4), Cut(start: 6, end: 7)])
        let a = FFmpegCommand.arguments(spec)
        XCTAssertFalse(a.contains("-ss"), "pieces are cut by the filter, not by seeking")
        let graph = a[a.firstIndex(of: "-filter_complex")! + 1]
        XCTAssertTrue(graph.contains("trim=start=1:end=3") && graph.contains("trim=start=4:end=6") && graph.contains("trim=start=7:end=9"))
        XCTAssertTrue(graph.contains("concat=n=3:v=1:a=1[vj][aj]"))
        XCTAssertTrue(graph.contains("[aj]atempo=2[aout]"))
        XCTAssertTrue(a.contains("[vout]") && a.contains("[aout]"))
        XCTAssertEqual(FFmpegCommand.expectedDuration(spec), 3, "6 s kept at 2×")
    }

    func testEdgeCutsBecomeATrim() {
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: ConversionSettings(), media: media, cuts: [Cut(start: 0, end: 2), Cut(start: 8, end: 10)])
        let a = FFmpegCommand.arguments(spec)
        XCTAssertFalse(a.contains("-filter_complex"))
        XCTAssertEqual(a[a.firstIndex(of: "-ss")! + 1], "2")
        XCTAssertEqual(a[a.firstIndex(of: "-t")! + 1], "6")
        XCTAssertEqual(FFmpegCommand.expectedDuration(spec), 6)
    }

    func testCopyModeReencodesWhenSplicing() {
        var settings = ConversionSettings(); settings.codec = .copy
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: settings, media: media, cuts: [Cut(start: 4, end: 5)])
        XCTAssertTrue(FFmpegCommand.arguments(spec).contains("libx264"))
        XCTAssertTrue(FFmpegCommand.notes(spec).contains { $0.contains("re-encode") })
    }

    func testEverythingRemovedIsBlocked() {
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: ConversionSettings(), media: media, cuts: [Cut(start: 0, end: 10)])
        XCTAssertNotNil(FFmpegCommand.blockingProblem(spec))
    }
}

final class FrameTests: XCTestCase {
    func testFramesAndTimecodes() {
        let clock = FrameClock(fps: 30)
        XCTAssertEqual(clock.frame(at: 0), 0)
        XCTAssertEqual(clock.frame(at: 5.433), 162)
        XCTAssertEqual(clock.frame(at: clock.time(ofFrame: 163)), 163, "a frame's start time maps back to it")
        XCTAssertEqual(clock.timecode(65.5), "00:01:05:15")
        XCTAssertEqual(clock.format(5.4333, .time), "0:05.433")
        XCTAssertEqual(clock.format(5.4334, .frames), "163")
        XCTAssertEqual(clock.format(5.4333, .frames), "162", "just before frame 163 starts")
        XCTAssertEqual(TimeFormat.precise(3725.25), "1:02:05.250")
        XCTAssertEqual(FrameClock(fps: nil).fps, 30, "unknown frame rates count at 30 fps")
    }

    func testParsingEachUnit() {
        let clock = FrameClock(fps: 60)
        XCTAssertEqual(clock.parse("1:05.5", .time), 65.5)
        XCTAssertEqual(clock.parse("120", .frames), 2)
        XCTAssertNil(clock.parse("1.5", .frames))
        XCTAssertEqual(clock.parse("00:00:02:30", .timecode), 2.5)
        XCTAssertEqual(clock.parse("02:30", .timecode), 2.5)
        XCTAssertNil(clock.parse("2", .timecode))
    }
}

final class CropTests: XCTestCase {
    func testRectHelpers() {
        XCTAssertTrue(CropRect.full.isFull)
        let c = CropRect(x: 0.9, y: -0.2, width: 0.5, height: 0.01).clamped
        XCTAssertEqual(c.x, 0.5); XCTAssertEqual(c.y, 0); XCTAssertEqual(c.height, CropRect.minimumSize)
        let square = CropRect.centered(aspect: 1, in: (1920, 1080))
        XCTAssertEqual(square.width * 1920, 1080, accuracy: 0.5)
        XCTAssertEqual(square.height, 1)
        let px = CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5).pixels(width: 601, height: 401)
        XCTAssertEqual(px.width % 2, 0); XCTAssertEqual(px.height % 2, 0)
        XCTAssertEqual(px.width, 300); XCTAssertEqual(px.height, 200)
    }

    func testCropFilterComesFirstAndForcesReencode() {
        var settings = ConversionSettings(); settings.codec = .copy; settings.maxHeight = 360
        let spec = JobSpec(input: URL(fileURLWithPath: "/in/a.mov"), output: URL(fileURLWithPath: "/out/a.mp4"),
                           settings: settings, media: MediaInfo(duration: 4, frameRate: 30),
                           crop: CropRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6))
        let a = FFmpegCommand.arguments(spec)
        let vf = a[a.firstIndex(of: "-vf")! + 1]
        XCTAssertTrue(vf.hasPrefix("crop=w=trunc(iw*0.5/2)*2:h=trunc(ih*0.6/2)*2:x=trunc(iw*0.1):y=trunc(ih*0.2)"), vf)
        XCTAssertTrue(vf.contains("scale="), "resizing applies to the cropped picture")
        XCTAssertTrue(a.contains("libx264"))
        XCTAssertNil(JobSpec(input: spec.input, output: spec.output, settings: settings, crop: .full).crop, "a full crop is no crop")
    }
}

final class PresetTests: XCTestCase {
    func testPartialSettingsDecode() throws {
        let s = try JSONDecoder().decode(ConversionSettings.self, from: Data(#"{"format":"gif","crf":30}"#.utf8))
        XCTAssertEqual(s.format, .gif)
        XCTAssertEqual(s.crf, 30)
        XCTAssertEqual(s.codec, .h264)
        XCTAssertEqual(s.speed, 1)
        XCTAssertNil(s.outputFolder)
    }

    func testBuiltInsRoundTrip() throws {
        let data = try JSONEncoder().encode(Preset.builtIns)
        XCTAssertEqual(try JSONDecoder().decode([Preset].self, from: data), Preset.builtIns)
        XCTAssertTrue(Preset.builtIns.allSatisfy(\.isBuiltIn))
    }
}
