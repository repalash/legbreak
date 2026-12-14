import XCTest
import AVFoundation
import ImageIO
import LegbreakCore
@testable import LegbreakEngine

final class VideoExporterTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("legbreak-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A short H.264 movie at 30 fps with an AAC tone, like a screen recording.
    private func makeMovie(seconds: Int = 3, width: Int = 320, height: Int = 240) async throws -> URL {
        let url = dir.appendingPathComponent("in-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
        // Real-time inputs don't wait on each other, so writing frame by frame can't stall on interleaving
        video.expectsMediaDataInRealTime = true
        audio.expectsMediaDataInRealTime = true
        writer.add(video)
        writer.add(audio)
        writer.metadata = [{
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataCreationDate
            item.value = "2026-12-10T14:32:08Z" as NSString
            return item
        }()]
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        // Interleave each video frame with its 1/30 s of audio, as AVAssetWriter expects
        let rate = 44_100.0
        let perFrame = Int(rate) / 30
        var format = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                 mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
                                                 mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        for i in 0..<(seconds * 30) {
            while !video.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!), Int32(i * 4 % 255), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))

            // A 440 Hz tone, as 16-bit mono PCM
            while !audio.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            let first = i * perFrame
            let samples = (0..<perFrame).map { Int16(sin(Double(first + $0) / rate * 2 * .pi * 440) * 8000) }
            var block: CMBlockBuffer?
            let bytes = perFrame * 2
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                               customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
            samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block!, formatDescription: description!, sampleCount: perFrame,
                presentationTimeStamp: CMTime(value: CMTimeValue(first), timescale: CMTimeScale(rate)),
                packetDescriptions: nil, sampleBufferOut: &sample)
            audio.append(sample!)
        }
        video.markAsFinished()
        audio.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
        return url
    }

    private func info(_ url: URL) async throws -> (duration: Double, size: CGSize, fps: Float, audio: Int, metadata: Int) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video).first
        var size = CGSize.zero
        var fps: Float = 0
        if let video {
            let (natural, transform) = try await video.load(.naturalSize, .preferredTransform)
            let box = CGRect(origin: .zero, size: natural).applying(transform)
            size = CGSize(width: abs(box.width), height: abs(box.height))
            fps = try await video.load(.nominalFrameRate)
        }
        let audio = try await asset.loadTracks(withMediaType: .audio).count
        let metadata = try await asset.load(.metadata).count
        return (duration, size, fps, audio, metadata)
    }

    func testTrimAndSpeedUp() async throws {
        let input = try await makeMovie(seconds: 3)
        var s = ConversionSettings()
        s.speed = 2
        let out = dir.appendingPathComponent("fast.mp4")
        let seen = ProgressBox()
        try await VideoExporter.export(ExportRequest(input: input, output: out, settings: s, trimStart: 0.5, trimEnd: 2.5)) {
            seen.add($0)
        }
        let result = try await info(out)
        XCTAssertEqual(result.duration, 1.0, accuracy: 0.1, "2 s kept at 2× is 1 s")
        XCTAssertEqual(result.size, CGSize(width: 320, height: 240))
        XCTAssertEqual(result.audio, 1, "audio kept")
        XCTAssertLessThanOrEqual(result.fps, 31, "speeding up keeps the frame rate instead of doubling it")
        XCTAssertEqual(seen.values.last, 1)
    }

    func testRemoveAudioResizeAndFrameRate() async throws {
        let input = try await makeMovie(seconds: 2)
        var s = ConversionSettings()
        s.removeAudio = true
        s.maxHeight = 120
        s.fps = 15
        s.format = .mov
        let out = dir.appendingPathComponent("small.mov")
        try await VideoExporter.export(ExportRequest(input: input, output: out, settings: s))
        let result = try await info(out)
        XCTAssertEqual(result.size, CGSize(width: 160, height: 120))
        XCTAssertEqual(result.audio, 0)
        XCTAssertEqual(result.fps, 15, accuracy: 1)
        XCTAssertEqual(result.duration, 2, accuracy: 0.1)
    }

    func testMetadataKeptOrStripped() async throws {
        let input = try await makeMovie(seconds: 1)
        let kept = dir.appendingPathComponent("kept.mov")
        var s = ConversionSettings()
        s.format = .mov
        try await VideoExporter.export(ExportRequest(input: input, output: kept, settings: s))
        let keptCount = try await info(kept).metadata
        XCTAssertGreaterThan(keptCount, 0, "metadata kept by default")

        s.stripMetadata = true
        let stripped = dir.appendingPathComponent("stripped.mov")
        try await VideoExporter.export(ExportRequest(input: input, output: stripped, settings: s))
        let strippedCount = try await info(stripped).metadata
        XCTAssertEqual(strippedCount, 0, "metadata removed")
    }

    func testPassthroughTrim() async throws {
        let input = try await makeMovie(seconds: 3)
        var s = ConversionSettings()
        s.codec = .copy
        XCTAssertTrue(VideoExporter.isPassthrough(s))
        let out = dir.appendingPathComponent("copy.mp4")
        try await VideoExporter.export(ExportRequest(input: input, output: out, settings: s, trimStart: 1, trimEnd: 2))
        let result = try await info(out)
        XCTAssertEqual(result.duration, 1, accuracy: 0.35, "cuts near the keyframes")
        s.speed = 2
        XCTAssertFalse(VideoExporter.isPassthrough(s), "a speed change needs a re-encode")
    }

    func testGIF() async throws {
        let input = try await makeMovie(seconds: 3)
        var s = ConversionSettings()
        s.format = .gif
        s.maxHeight = 120
        s.fps = 10
        s.speed = 2
        let out = dir.appendingPathComponent("clip.gif")
        try await VideoExporter.export(ExportRequest(input: input, output: out, settings: s, trimStart: 0, trimEnd: 2))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(out as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 10, "2 s at 2× is 1 s, at 10 fps")
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual(props?[kCGImagePropertyPixelHeight] as? Int, 120)
    }

    func testRemovedPartsAreLeftOut() async throws {
        let input = try await makeMovie(seconds: 3)
        let out = dir.appendingPathComponent("spliced.mp4")
        try await VideoExporter.export(ExportRequest(input: input, output: out, settings: ConversionSettings(),
                                                     cuts: [Cut(start: 0.5, end: 1), Cut(start: 2, end: 2.5)]))
        let result = try await info(out)
        XCTAssertEqual(result.duration, 2, accuracy: 0.1, "3 s minus two half-second parts")
        XCTAssertEqual(result.audio, 1)

        var copy = ConversionSettings()
        copy.codec = .copy
        XCTAssertFalse(VideoExporter.isPassthrough(copy, cuts: [Cut(start: 1, end: 2)]), "splicing needs a re-encode")

        var gif = ConversionSettings()
        gif.format = .gif
        gif.fps = 10
        let gifOut = dir.appendingPathComponent("spliced.gif")
        try await VideoExporter.export(ExportRequest(input: input, output: gifOut, settings: gif, cuts: [Cut(start: 1, end: 2)]))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gifOut as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 20, "2 s kept at 10 fps")
    }

    func testCrop() async throws {
        let input = try await makeMovie(seconds: 1, width: 320, height: 240)
        let out = dir.appendingPathComponent("cropped.mp4")
        var copy = ConversionSettings()
        copy.codec = .copy   // cropping re-encodes anyway
        try await VideoExporter.export(ExportRequest(input: input, output: out, settings: copy,
                                                     crop: CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        let result = try await info(out)
        XCTAssertEqual(result.size, CGSize(width: 160, height: 120))

        var small = ConversionSettings()
        small.maxHeight = 60
        let scaled = dir.appendingPathComponent("cropped-small.mp4")
        try await VideoExporter.export(ExportRequest(input: input, output: scaled, settings: small,
                                                     crop: CropRect(x: 0, y: 0, width: 0.5, height: 0.5)))
        let scaledInfo = try await info(scaled)
        XCTAssertEqual(scaledInfo.size, CGSize(width: 80, height: 60), "the size limit applies to the cropped picture")

        var gif = ConversionSettings()
        gif.format = .gif
        gif.maxHeight = 120
        let gifOut = dir.appendingPathComponent("cropped.gif")
        try await VideoExporter.export(ExportRequest(input: input, output: gifOut, settings: gif,
                                                     crop: CropRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gifOut as CFURL, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual(props?[kCGImagePropertyPixelWidth] as? Int, 80)
        XCTAssertEqual(props?[kCGImagePropertyPixelHeight] as? Int, 120)
    }

    func testRemovingEverythingIsRejected() async throws {
        let input = try await makeMovie(seconds: 1)
        let out = dir.appendingPathComponent("none.mp4")
        do {
            try await VideoExporter.export(ExportRequest(input: input, output: out, settings: ConversionSettings(),
                                                         cuts: [Cut(start: 0, end: 1)]))
            XCTFail("should throw")
        } catch let error as ExportError {
            XCTAssertEqual(error, .nothingLeft)
        }
    }

    func testEmptyTrimIsRejected() async throws {
        let input = try await makeMovie(seconds: 1)
        let out = dir.appendingPathComponent("none.mp4")
        do {
            try await VideoExporter.export(ExportRequest(input: input, output: out, settings: ConversionSettings(),
                                                         trimStart: 0.8, trimEnd: 0.8))
            XCTFail("should throw")
        } catch let error as ExportError {
            XCTAssertEqual(error, .emptyRange)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }
}

final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    func add(_ v: Double) { lock.lock(); stored.append(v); lock.unlock() }
    var values: [Double] { lock.lock(); defer { lock.unlock() }; return stored }
}
