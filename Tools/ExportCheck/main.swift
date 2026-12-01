// Headless export test. Built by Tools/test-export.sh together with the app's non-UI sources.
// Usage: ExportCheck <work-dir>
// Generates a 10 s test tone (+ a 48 kHz mono FLAC variant) and a test image, exports reels,
// then checks size, frame rate, frame count, duration and audio format of the result.

import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let work = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
var failures = 0

func check(_ ok: Bool, _ what: String) {
    print("  \(ok ? "PASS" : "FAIL")  \(what)")
    if !ok { failures += 1 }
}

// MARK: - Test media

func makeTone(url: URL, seconds: Double, sampleRate: Double, channels: AVAudioChannelCount) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
    let frames = AVAudioFrameCount(seconds * sampleRate)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for c in 0..<Int(channels) {
        let p = buffer.floatChannelData![c]
        for i in 0..<Int(frames) {
            let t = Double(i) / sampleRate
            // 220 Hz tone with a "kick" envelope every 0.5 s and a slow swell.
            let beat = t.truncatingRemainder(dividingBy: 0.5)
            let kick = exp(-beat * 12)
            let swell = 0.25 + 0.75 * (0.5 - 0.5 * cos(2 * .pi * t / seconds))
            p[i] = Float(sin(2 * .pi * 220 * t) * (0.15 + 0.6 * kick) * swell)
        }
    }
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                                   AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
                                   AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    try file.write(from: buffer)
}

/// 2.5 s, 30 fps, 640×360 H.264 clip: a moving white square on a color sweep, with a red
/// marker in the top-left corner to check orientation. Shorter than the song, so it must loop.
func makeVideo(url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let w = 640, h = 360, fps: Int32 = 30, frames = 75
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for i in 0..<frames {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        let buffer = pb!
        CVPixelBufferLockBaseAddress(buffer, [])
        let ctx = FrameRenderer.makeContext(width: w, height: h, data: CVPixelBufferGetBaseAddress(buffer),
                                            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))!
        let f = Double(i) / Double(frames)
        ctx.setFillColor(CGColor(srgbRed: 0.1 + 0.6 * f, green: 0.2, blue: 0.8 - 0.6 * f, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 40 + f * Double(w - 200), y: 110, width: 120, height: 120))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: h - 60, width: 60, height: 60))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? ReelError.renderFailed }
}

func makeImage(url: URL) throws {
    let w = 1200, h = 1500
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let colors = [CGColor(srgbRed: 1, green: 0.45, blue: 0.2, alpha: 1), CGColor(srgbRed: 0.25, green: 0.1, blue: 0.6, alpha: 1)]
    let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85))
    ctx.fillEllipse(in: CGRect(x: 350, y: 500, width: 500, height: 500))
    // Marker in the image's top-left corner to verify orientation.
    ctx.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: h - 150, width: 150, height: 150))
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { throw ReelError.renderFailed }
}

func savePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

// MARK: - Inspection

func countVideoFrames(_ asset: AVAsset, track: AVAssetTrack) throws -> Int {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    reader.startReading()
    var n = 0
    while let sample = output.copyNextSampleBuffer() {
        n += CMSampleBufferGetNumSamples(sample)
    }
    return n
}

func verify(_ url: URL, expectedDuration: Double, label: String) async throws {
    print("\n[\(label)] \(url.lastPathComponent)")
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    check(videoTracks.count == 1 && audioTracks.count == 1, "1 video + 1 audio track")
    guard let v = videoTracks.first, let a = audioTracks.first else { return }

    let size = try await v.load(.naturalSize)
    let fps = try await v.load(.nominalFrameRate)
    let vRange = try await v.load(.timeRange)
    let frames = try countVideoFrames(asset, track: v)
    let vFormat = try await v.load(.formatDescriptions).first!
    let codec = CMFormatDescriptionGetMediaSubType(vFormat)
    let vRate = try await v.load(.estimatedDataRate)

    let aFormat = try await a.load(.formatDescriptions).first!
    let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(aFormat)!.pointee
    let aRate = try await a.load(.estimatedDataRate)
    let aRange = try await a.load(.timeRange)

    let expectedFrames = Int((expectedDuration * 30).rounded(.up))
    print(String(format: "  video: %.0f×%.0f, %.3f fps, %d frames, %.3f s, %.1f Mbps, codec %@",
                 size.width, size.height, fps, frames, vRange.duration.seconds, vRate / 1e6,
                 NSFileTypeForHFSTypeCode(codec) ?? "?"))
    print(String(format: "  audio: %.0f Hz, %d ch, format %@, %.0f kbps, %.3f s",
                 asbd.mSampleRate, asbd.mChannelsPerFrame,
                 NSFileTypeForHFSTypeCode(asbd.mFormatID) ?? "?", aRate / 1000, aRange.duration.seconds))
    print(String(format: "  file duration %.4f s (audio source %.4f s)", duration, expectedDuration))

    check(size == CGSize(width: 1080, height: 1920), "resolution 1080×1920")
    check(abs(fps - 30) < 0.05, "frame rate 30 fps")
    check(frames == expectedFrames, "frame count \(frames) == \(expectedFrames)")
    check(codec == kCMVideoCodecType_H264, "H.264 video")
    check(asbd.mFormatID == kAudioFormatMPEG4AAC && asbd.mSampleRate == 44100 && asbd.mChannelsPerFrame == 2,
          "AAC 44.1 kHz stereo audio")
    check(abs(duration - expectedDuration) < 0.02, String(format: "duration matches audio (Δ %.4f s)", duration - expectedDuration))

    // Grab a frame for visual inspection.
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let (frame, _) = try await generator.image(at: CMTime(seconds: expectedDuration / 2, preferredTimescale: 600))
    let png = url.deletingPathExtension().appendingPathExtension("frame.png")
    savePNG(frame, to: png)
    print("  mid frame → \(png.path)")
}

// MARK: - Run

let imageURL = work.appendingPathComponent("test-image.png")
let toneURL = work.appendingPathComponent("test-tone.wav")
try makeImage(url: imageURL)
try makeTone(url: toneURL, seconds: 10, sampleRate: 44_100, channels: 2)

// 48 kHz mono FLAC to exercise resampling + mono upmix.
let monoWav = work.appendingPathComponent("test-mono48k.wav")
let flacURL = work.appendingPathComponent("test-mono48k.flac")
try makeTone(url: monoWav, seconds: 10, sampleRate: 48_000, channels: 1)
let afconvert = Process()
afconvert.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
afconvert.arguments = ["-f", "flac", "-d", "flac", monoWav.path, flacURL.path]
try? FileManager.default.removeItem(at: flacURL)
try afconvert.run()
afconvert.waitUntilExit()

let image = try MediaLoader.loadImage(url: imageURL, maxPixelSize: 2560)

for (audioURL, label) in [(toneURL, "WAV 44.1k stereo"), (flacURL, "FLAC 48k mono")] {
    let waveform = try WaveformAnalyzer.analyze(url: audioURL)
    print("\nanalyzed \(audioURL.lastPathComponent): \(waveform.bars.count) bars, \(waveform.duration) s, " +
          String(format: "min %.2f max %.2f", waveform.bars.min() ?? 0, waveform.bars.max() ?? 0))

    // Still frame straight from the renderer (no encoding).
    let renderer = try FrameRenderer(image: image, bars: waveform.bars, style: ReelStyle())
    if let still = renderer.makeImage(time: 5) {
        savePNG(still, to: work.appendingPathComponent("render-t5-\(audioURL.pathExtension).png"))
    }

    let out = work.appendingPathComponent(audioURL.deletingPathExtension().lastPathComponent + "_reel.mp4")
    let job = ExportJob(audioURL: audioURL, image: image, waveform: waveform, style: ReelStyle(), destination: out)
    let start = Date()
    try await VideoExporter.export(job) { _ in }
    print(String(format: "exported in %.2f s", Date().timeIntervalSince(start)))
    try await verify(out, expectedDuration: waveform.duration, label: label)
}

// Image background: blurred, dimmed cover behind the image.
do {
    var style = ReelStyle()
    style.backgroundFill = .cover
    let waveform = try WaveformAnalyzer.analyze(url: toneURL)
    let renderer = try FrameRenderer(image: image, bars: waveform.bars, style: style)
    print("\n[image background]")
    if let still = renderer.makeImage(time: 5) {
        savePNG(still, to: work.appendingPathComponent("render-t5-imagebg.png"))
        check(true, "renders a frame with an image background")
    } else {
        check(false, "renders a frame with an image background")
    }
    let out = work.appendingPathComponent("imagebg_reel.mp4")
    let job = ExportJob(audioURL: toneURL, image: image, waveform: waveform, style: style, destination: out)
    try await VideoExporter.export(job) { _ in }
    try await verify(out, expectedDuration: waveform.duration, label: "image background")
}

// Video cover and video background (a 2.5 s clip looping under a 10 s song).
do {
    let videoURL = work.appendingPathComponent("test-clip.mov")
    try await makeVideo(url: videoURL)
    let info = try await MediaLoader.loadVideoInfo(url: videoURL)
    print("\n[video] test-clip.mov: \(Int(info.size.width))×\(Int(info.size.height)), \(info.duration) s")
    check(info.size == CGSize(width: 640, height: 360), "video size read")

    let reader = try await VideoFrameReader.open(info)
    let a = reader.frame(at: 0.5), b = reader.frame(at: 3.0)       // 3.0 s loops to 0.5 s
    check(a != nil && b != nil, "video frames decode, including after looping")

    let waveform = try WaveformAnalyzer.analyze(url: toneURL)
    let cases: [(String, Visual, Visual?, BackgroundFill)] = [
        ("video cover, cover fill", .video(info), nil, .cover),
        ("image cover, video file fill", .image(image), .video(info), .file),
    ]
    for (i, (label, cover, file, fill)) in cases.enumerated() {
        var style = ReelStyle()
        style.backgroundFill = fill
        let renderer = try FrameRenderer(cover: try await FrameSource.open(cover),
                                         backgroundFile: try await file.asyncMap { try await FrameSource.open($0) },
                                         bars: waveform.bars, style: style)
        if let still = renderer.makeImage(time: 5) {
            savePNG(still, to: work.appendingPathComponent("render-t5-video\(i).png"))
        }
        let out = work.appendingPathComponent("video\(i)_reel.mp4")
        let job = ExportJob(audioURL: toneURL, cover: cover, backgroundFile: file, waveform: waveform,
                            style: style, destination: out)
        let start = Date()
        try await VideoExporter.export(job) { _ in }
        print(String(format: "exported in %.2f s", Date().timeIntervalSince(start)))
        try await verify(out, expectedDuration: waveform.duration, label: label)
    }
}

// Cancellation: start an export, cancel it, make sure no output is left behind.
do {
    let waveform = try WaveformAnalyzer.analyze(url: toneURL)
    let out = work.appendingPathComponent("cancelled.mp4")
    try? FileManager.default.removeItem(at: out)
    let job = ExportJob(audioURL: toneURL, image: image, waveform: waveform, style: ReelStyle(), destination: out)
    let task = Task { try await VideoExporter.export(job) { _ in } }
    try await Task.sleep(nanoseconds: 50_000_000)
    task.cancel()
    let result = await task.result
    print("\n[cancel]")
    if case .failure(let error) = result {
        check(error is CancellationError, "cancel throws CancellationError (\(type(of: error)))")
    } else {
        check(false, "cancel throws CancellationError (export finished before cancel)")
    }
    check(!FileManager.default.fileExists(atPath: out.path), "no output file after cancel")
}

// Unreadable input → clear error.
do {
    let bogus = work.appendingPathComponent("not-audio.mp3")
    try Data("hello".utf8).write(to: bogus)
    print("\n[bad input]")
    do {
        _ = try WaveformAnalyzer.analyze(url: bogus)
        check(false, "bad audio rejected")
    } catch {
        check(error is ReelError, "bad audio rejected: \(error.localizedDescription.split(separator: "\n").first ?? "")")
    }
}

print(failures == 0 ? "\nALL CHECKS PASSED" : "\n\(failures) CHECK(S) FAILED")
exit(failures == 0 ? 0 : 1)
