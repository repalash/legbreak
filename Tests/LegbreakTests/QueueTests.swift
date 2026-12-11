// End-to-end test of the conversion queue (AppStore) with a stand-in ffmpeg (Fixtures/fake-ffmpeg.sh).
// Makes real short videos with AVFoundation, so it needs macOS.
import XCTest
import AVFoundation
import AppKit
import LegbreakCore
@testable import Legbreak

private func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(ok, what, file: file, line: line)
}

/// Writes a short real H.264 .mov so AVFoundation can read its length.
func makeVideo(_ url: URL, seconds: Int = 3) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320,
        kCVPixelBufferHeightKey as String: 240])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for i in 0..<(seconds * 30) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        memset(CVPixelBufferGetBaseAddress(pb!), Int32(i * 3 % 255), CVPixelBufferGetDataSize(pb!))
        CVPixelBufferUnlockBaseAddress(pb!, [])
        adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
}

@MainActor
func waitFor(_ what: String, timeout: Double = 20, _ cond: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !cond() {
        if Date() > end { print("      (timed out waiting for \(what))"); return false }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return true
}

final class QueueTests: XCTestCase {
    private let fakeFFmpeg = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/fake-ffmpeg.sh").path

    override func tearDown() {
        for key in ["ffmpegPath", "presets", "defaultPresetID", "autoStart"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    @MainActor
    func testQueueEndToEnd() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("legbreak-e2e")
        try? fm.removeItem(at: root)
        let inDir = root.appendingPathComponent("in"), outDir = root.appendingPathComponent("out")
        try fm.createDirectory(at: inDir, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("ffmpeg.log").path
        setenv("FAKE_LOG", log, 1)
        UserDefaults.standard.set(fakeFFmpeg, forKey: "ffmpegPath")
        UserDefaults.standard.set(false, forKey: "autoStart")
        UserDefaults.standard.removeObject(forKey: "presets")
        UserDefaults.standard.removeObject(forKey: "defaultPresetID")

        let store = AppStore.shared
        check(store.presets.count == Preset.builtIns.count, "built-in presets loaded")

        // 1. A normal conversion, with output folder + move original to Trash
        let rec = inDir.appendingPathComponent("Screen Recording 1.mov")
        try await makeVideo(rec)
        store.add([rec])
        check(store.jobs.count == 1 && store.selection == store.jobs.first?.id, "file added and selected")
        let job = store.jobs[0]
        _ = await waitFor("probe") { job.media.duration != nil }
        check(abs((job.media.duration ?? 0) - 3) < 0.1, "length read: \(job.media.duration ?? -1)s, \(job.media.width ?? 0)x\(job.media.height ?? 0)")
        store.add([rec])
        check(store.jobs.count == 1, "adding the same file again doesn't duplicate it")

        job.settings.outputFolder = outDir.path
        job.settings.trashOriginal = true
        var seen: [Double] = []
        store.enqueue(job)
        check(job.status == .running, "starts running")
        _ = await waitFor("done") {
            if seen.last != job.progress { seen.append(job.progress) }
            return job.isFinished
        }
        let out = outDir.appendingPathComponent("Screen Recording 1.mp4")
        check(job.status == .done, "finished: \(job.status) \(job.message ?? "")")
        check(seen.filter { $0 > 0 && $0 < 1 }.count >= 3, "progress moved in steps: \(seen.map { String(format: "%.2f", $0) }.joined(separator: " "))")
        check(fm.fileExists(atPath: out.path) && job.output?.path == out.path, "output saved as \(job.output?.lastPathComponent ?? "nil") in the chosen folder")
        check(!fm.fileExists(atPath: rec.path), "original moved to Trash")
        check(job.message == "Original moved to Trash", "message: \(job.message ?? "nil")")
        check((try? fm.contentsOfDirectory(atPath: outDir.path))?.contains { $0.hasPrefix(".partial") } == false, "no partial file left")
        let logText = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        check(logText.contains("-progress pipe:1") && logText.contains(".partial-Screen Recording 1.mp4"), "ffmpeg got progress flag and wrote to a temp name")

        // 2. A failure keeps the original and shows FFmpeg's error
        let bad = inDir.appendingPathComponent("Broken.mov")
        try await makeVideo(bad, seconds: 1)
        store.add([bad])
        let badJob = store.jobs.last!
        _ = await waitFor("probe") { badJob.media.duration != nil }
        setenv("FAKE_MODE", "fail", 1)
        store.enqueue(badJob)
        _ = await waitFor("fail") { badJob.isFinished }
        unsetenv("FAKE_MODE")
        check(badJob.status == .failed, "failure reported")
        check(badJob.message?.contains("can't read") == true && badJob.details?.contains("Invalid data") == true,
              "plain message + FFmpeg details: \(badJob.message ?? "nil")")
        check(fm.fileExists(atPath: bad.path), "original kept after failure")
        check((try? fm.contentsOfDirectory(atPath: inDir.path))?.contains { $0.hasPrefix(".partial") } == false, "no partial file after failure")

        // 3. Cancel mid-way
        setenv("FAKE_MODE", "slow", 1)
        let slow = inDir.appendingPathComponent("Long.mov")
        try await makeVideo(slow)
        store.add([slow])
        let slowJob = store.jobs.last!
        _ = await waitFor("probe") { slowJob.media.duration != nil }
        store.enqueue(slowJob)
        _ = await waitFor("progress") { slowJob.progress > 0.1 }
        store.cancel(slowJob)
        _ = await waitFor("cancel") { slowJob.isFinished }
        check(slowJob.status == .cancelled, "cancelled: \(slowJob.status)")
        check(fm.fileExists(atPath: slow.path), "original kept after cancel")
        check(!fm.fileExists(atPath: inDir.appendingPathComponent("Long.mp4").path)
              && (try? fm.contentsOfDirectory(atPath: inDir.path))?.contains { $0.hasPrefix(".partial") } == false,
              "nothing left behind after cancel")
        unsetenv("FAKE_MODE")

        // 4. Several at once run one after another, and names never clash
        store.clearFinished()
        check(store.jobs.isEmpty, "clear finished empties the list")
        try? "".write(toFile: log, atomically: true, encoding: .utf8)
        let a = inDir.appendingPathComponent("A.mov"), b = inDir.appendingPathComponent("B.mov")
        try await makeVideo(a, seconds: 1); try await makeVideo(b, seconds: 1)
        _ = fm.createFile(atPath: inDir.appendingPathComponent("A.mp4").path, contents: Data("keep me".utf8))
        store.add([a, b])
        _ = await waitFor("probe") { store.jobs.allSatisfy { $0.media.duration != nil } }
        check(store.readyCount == 2, "two ready")
        store.enqueueAllReady()
        check(store.jobs.filter { $0.status == .running }.count == 1, "only one runs at a time")
        _ = await waitFor("both done") { store.jobs.allSatisfy { $0.isFinished } }
        check(store.jobs.allSatisfy { $0.status == .done }, "both done")
        let lines = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map { String($0.split(separator: " ").first ?? "") }
        check(lines == ["START", "END", "START", "END"], "ran in sequence: \(lines.joined(separator: ","))")
        check((try? String(contentsOfFile: inDir.appendingPathComponent("A.mp4").path, encoding: .utf8)) == "keep me"
              && fm.fileExists(atPath: inDir.appendingPathComponent("A 2.mp4").path), "existing A.mp4 untouched, new one saved as A 2.mp4")
        check(fm.fileExists(atPath: a.path), "original kept when Trash option is off")

        // 5. Presets: save, update, delete, persist; default preset applies to new files
        var tutorial = ConversionSettings(); tutorial.speed = 1.5
        let p = store.addPreset(name: "Tutorial 1.5x", settings: tutorial)
        var changed = p.settings; changed.crf = 28
        store.updatePreset(p.id, settings: changed)
        let saved = try JSONDecoder().decode([Preset].self, from: UserDefaults.standard.data(forKey: "presets")!)
        check(saved.first { $0.id == p.id }?.settings.crf == 28, "custom preset saved and updated")
        store.deletePreset(p.id)
        check(store.preset(p.id) == nil, "preset deleted")
        UserDefaults.standard.set(Preset.builtIns[3].id.uuidString, forKey: "defaultPresetID")
        let c = inDir.appendingPathComponent("C.mov"); try await makeVideo(c, seconds: 1)
        store.add([c])
        check(store.jobs.last?.settings.speed == 2 && store.jobs.last?.settings.removeAudio == true, "new files use the default preset from Settings")

        // 6. Auto-start setting
        UserDefaults.standard.set(true, forKey: "autoStart")
        let d = inDir.appendingPathComponent("D.mov"); try await makeVideo(d, seconds: 1)
        store.add([d])
        let dJob = store.jobs.last!
        _ = await waitFor("auto start") { dJob.isFinished }
        check(dJob.status == .done, "auto-start converts without clicking")
        UserDefaults.standard.set(false, forKey: "autoStart")

        // 7. A file deleted after it was added (e.g. by another script) gets a clear message, not silence
        let gone = inDir.appendingPathComponent("Gone.mov"); try await makeVideo(gone, seconds: 1)
        store.add([gone])
        let goneJob = store.jobs.last!
        try fm.removeItem(at: gone)
        store.enqueue(goneJob)
        check(goneJob.status == .failed && goneJob.message?.contains("gone") == true, "deleted file explained: \(goneJob.message ?? "nil")")

        // 8. Unreadable file and unwritable save folder are caught before FFmpeg runs
        let locked = inDir.appendingPathComponent("Locked.mov"); try await makeVideo(locked, seconds: 1)
        store.add([locked])
        let lockedJob = store.jobs.last!
        _ = await waitFor("probe") { lockedJob.media.duration != nil }
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        store.enqueue(lockedJob)
        check(lockedJob.status == .failed && lockedJob.needsAccess && lockedJob.message?.contains("read this file") == true,
              "unreadable file explained: \(lockedJob.message ?? "nil")")
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        let readOnly = root.appendingPathComponent("readonly")
        try fm.createDirectory(at: readOnly, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        lockedJob.settings.outputFolder = readOnly.path
        store.enqueue(lockedJob)
        check(lockedJob.status == .failed && lockedJob.needsAccess && lockedJob.message?.contains("can't save into") == true,
              "unwritable folder explained: \(lockedJob.message ?? "nil")")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path)

        // 9. Trash Original button
        lockedJob.settings.outputFolder = nil
        store.trashOriginal(lockedJob)
        check(!fm.fileExists(atPath: locked.path) && !lockedJob.inputExists && lockedJob.status == .ready
              && lockedJob.message == "Original moved to Trash", "Trash Original moves it and resets the item: \(lockedJob.message ?? "nil")")
        store.trashOriginal(lockedJob)
        check(lockedJob.message?.contains("already") == true, "trashing twice is harmless")

        // 10. Friendly explanations of FFmpeg errors
        let missing = URL(fileURLWithPath: "/nope.mov")
        check(AppStore.explain("x", input: missing).0.contains("moved or deleted while"), "deleted while converting")
        check(AppStore.explain("out.mp4: Permission denied", input: c).1, "permission denied flagged as access")
        check(AppStore.explain("Error writing trailer: No space left on device", input: c).0.contains("disk is full"), "disk full")
        check(AppStore.explain("Unknown encoder 'libx265'", input: c).0.contains("encoder"), "missing encoder")
        check(AppStore.explain("Unrecognized option 'tune2'", input: c).0.contains("Advanced"), "bad extra option")

        // 11. FFmpeg missing gives a clear message
        UserDefaults.standard.set("/nope/ffmpeg", forKey: "ffmpegPath")
        let cJob = store.jobs.first { $0.input == c }!
        store.enqueue(cJob)
        check(cJob.status == .failed && cJob.message?.contains("brew install ffmpeg") == true, "missing FFmpeg explained")

        // 12. A hand-edited command is what runs, still through a temporary file and with progress
        UserDefaults.standard.set(fakeFFmpeg, forKey: "ffmpegPath")
        try? "".write(toFile: log, atomically: true, encoding: .utf8)
        let e = inDir.appendingPathComponent("Edited.mov"); try await makeVideo(e, seconds: 1)
        store.add([e])
        let eJob = store.jobs.last!
        _ = await waitFor("probe") { eJob.media.duration != nil }
        let customOut = outDir.appendingPathComponent("Hand made.mp4")
        eJob.customCommand = "ffmpeg -i '\(e.path)' -tune animation '\(customOut.path)'"
        check(eJob.canConvert, "edited command can run")
        store.enqueue(eJob)
        _ = await waitFor("edited done") { eJob.isFinished }
        let editedLog = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        check(eJob.status == .done && eJob.output?.path == customOut.path, "edited command saved to its own output: \(eJob.output?.path ?? eJob.message ?? "nil")")
        check(editedLog.contains("-tune animation") && editedLog.contains("-progress pipe:1") && editedLog.contains(".partial-Hand made.mp4"),
              "edited command ran with progress and a temporary name")
        eJob.customCommand = "ffmpeg -version"
        check(!eJob.canConvert, "a command with no input or output can't run")

        // 13. Trash Original without converting: the file goes to the Trash and leaves the list
        let t = inDir.appendingPathComponent("Retake.mov"); try await makeVideo(t, seconds: 1)
        store.add([t])
        let tJob = store.jobs.last!
        let countBefore = store.jobs.count
        UserDefaults.standard.set(false, forKey: "skipTrashConfirmation")
        store.requestTrash(tJob)
        check(store.pendingTrash === tJob && fm.fileExists(atPath: t.path), "asks before trashing")
        store.pendingTrash = nil
        store.confirmTrash(tJob)
        check(!fm.fileExists(atPath: t.path), "original moved to Trash without converting")
        check(store.jobs.count == countBefore - 1 && !store.jobs.contains { $0 === tJob }, "trashed video left the list")
        check(store.selection != tJob.id, "selection moved on")
        UserDefaults.standard.removeObject(forKey: "skipTrashConfirmation")

        // 14. Parts removed from the middle reach FFmpeg as a spliced filter graph
        try? "".write(toFile: log, atomically: true, encoding: .utf8)
        let sp = inDir.appendingPathComponent("Splice.mov"); try await makeVideo(sp, seconds: 3)
        store.add([sp])
        let spJob = store.jobs.last!
        _ = await waitFor("probe") { spJob.media.duration != nil }
        spJob.cuts = [Cut(start: 1, end: 1.5)]
        let expected = 2.5 / spJob.settings.speed   // the default preset here may speed it up
        check(abs((FFmpegCommand.expectedDuration(spJob.spec) ?? 0) - expected) < 0.05,
              "expected length counts the removed part: \(FFmpegCommand.expectedDuration(spJob.spec) ?? -1)")
        store.enqueue(spJob)
        _ = await waitFor("spliced done") { spJob.isFinished }
        let splicedLog = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        check(spJob.status == .done && splicedLog.contains("concat=n=2"), "removed part sent to FFmpeg: \(spJob.message ?? "")")

        try? fm.removeItem(at: root)
    }
}
