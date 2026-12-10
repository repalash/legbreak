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
