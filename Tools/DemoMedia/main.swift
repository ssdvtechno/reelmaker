// Builds the README demo: a looping synthwave cover video, a short synth track, an exported reel
// that uses the video as cover and blurred background, plus docs/reel.gif and docs/frame.png.
// Built by Tools/make-docs.sh together with the app's non-UI sources.
// Usage: DemoMedia <work-dir> <docs-dir>

import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let work = URL(fileURLWithPath: args.count > 1 ? args[1] : NSTemporaryDirectory())
let docs = URL(fileURLWithPath: args.count > 2 ? args[2] : "docs")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

// MARK: - Song

/// 24 s synthwave loop at 112 BPM: pad + bass from the start, drums from bar 3, arpeggio from bar 7.
func makeSong(url: URL) throws {
    let sr = 44_100.0, seconds = 24.0
    let n = Int(sr * seconds)
    let beat = 60.0 / 112
    let bar = beat * 4
    let chords: [[Double]] = [[220, 261.63, 329.63], [174.61, 220, 261.63], [130.81, 164.81, 196], [196, 246.94, 293.66]]
    let roots: [Double] = [55, 43.65, 65.41, 49]
    var left = [Float](repeating: 0, count: n), right = [Float](repeating: 0, count: n)
    var seed: UInt64 = 0x2545F4914F6CDD1D
    func noise() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(Int64(bitPattern: seed >> 11) % 1_000_000) / 500_000 - 1
    }
    func saw(_ phase: Double) -> Double { 2 * (phase - phase.rounded(.down)) - 1 }
    var padL = 0.0, padR = 0.0, bassLP = 0.0, hatPrev = 0.0, kickPhase = 0.0

    for i in 0..<n {
        let t = Double(i) / sr
        let barIndex = Int(t / bar)
        let chord = chords[barIndex % 4]
        let tb = t.truncatingRemainder(dividingBy: beat)          // time since beat
        let beatIndex = Int(t / beat) % 4
        let drums = barIndex >= 2
        let duck = drums ? 1 - 0.6 * exp(-tb * 9) : 1              // sidechain pump

        // Pad: detuned saws, one-pole low-pass.
        var rawL = 0.0, rawR = 0.0
        for f in chord {
            rawL += saw(t * f * 0.997) + saw(t * f * 2.003) * 0.5
            rawR += saw(t * f * 1.003) + saw(t * f * 1.997) * 0.5
        }
        padL += 0.06 * (rawL - padL)
        padR += 0.06 * (rawR - padR)
        var l = (padL + padR * 0.2) * 0.07 * duck
        var r = (padR + padL * 0.2) * 0.07 * duck

        // Bass: eighth notes on the root.
        let te = t.truncatingRemainder(dividingBy: beat / 2)
        let bassRaw = saw(t * roots[barIndex % 4]) * exp(-te * 6)
        bassLP += 0.12 * (bassRaw - bassLP)
        l += bassLP * 0.35 * duck
        r += bassLP * 0.35 * duck

        if drums {
            // Kick on every beat.
            let f = 45 + 90 * exp(-tb * 30)
            kickPhase += f / sr
            if tb < 1 / sr { kickPhase = 0 }
            let kick = sin(2 * .pi * kickPhase) * exp(-tb * 7) * 0.85
            l += kick; r += kick
            // Snare on 2 and 4.
            if beatIndex % 2 == 1 {
                let s = noise() * exp(-tb * 16) * 0.3 + sin(2 * .pi * 190 * tb) * exp(-tb * 25) * 0.2
                l += s; r += s
            }
            // Off-beat hats.
            let th = (t + beat / 2).truncatingRemainder(dividingBy: beat)
            let w = noise()
            let hat = (w - hatPrev) * exp(-th * 55) * 0.09
            hatPrev = w
            l += hat * 0.7; r += hat
        }

        // Arpeggio: 16th notes through the chord, an octave up.
        if barIndex >= 6 {
            let step = Int(t / (beat / 4))
            let f = chord[step % 3] * (step % 6 < 3 ? 2 : 4)
            let ts = t.truncatingRemainder(dividingBy: beat / 4)
            let sq = (t * f).truncatingRemainder(dividingBy: 1) < 0.5 ? 1.0 : -1.0
            let a = sq * exp(-ts * 14) * 0.05
            l += a * 0.6; r += a
        }

        let fade = min(1, min(t / 0.05, (seconds - t) / 2))
        left[i] = Float(l * fade)
        right[i] = Float(r * fade)
    }
    let peak = max(left.map(abs).max() ?? 1, right.map(abs).max() ?? 1)
    let gain = 0.9 / peak
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
    buffer.frameLength = AVAudioFrameCount(n)
    for i in 0..<n {
        buffer.floatChannelData![0][i] = left[i] * gain
        buffer.floatChannelData![1][i] = right[i] * gain
    }
    try? FileManager.default.removeItem(at: url)
    do {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ])
        try file.write(from: buffer)
    }   // file closes here
}

// MARK: - Cover video

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

struct Star { let x, y, size, phase: CGFloat; let speed: Int }

/// Draws one frame of the 4-second synthwave loop (y-up). `p` runs 0 ..< 1 over the loop.
func drawCover(_ ctx: CGContext, size s: CGFloat, p: CGFloat, stars: [Star]) {
    let horizon = s * 0.38
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // Sky.
    let sky = CGGradient(colorsSpace: space, colors: [rgb(0xFF8A5C), rgb(0xC2407F), rgb(0x4A1D6E), rgb(0x12082B)] as CFArray,
                         locations: [0, 0.18, 0.5, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: s), options: [.drawsAfterEndLocation])

    // Stars twinkle at whole-number speeds so the loop is seamless.
    for star in stars {
        let a = 0.35 + 0.65 * (0.5 + 0.5 * sin(2 * .pi * (p * CGFloat(star.speed) + star.phase)))
        ctx.setFillColor(rgb(0xFFFFFF, a))
        ctx.fillEllipse(in: CGRect(x: star.x, y: star.y, width: star.size, height: star.size))
    }

    // Sun with stripes sliding down.
    let r = s * 0.22
    let center = CGPoint(x: s / 2, y: horizon + r * 0.72)
    ctx.saveGState()
    let cut = CGMutablePath()
    cut.addRect(CGRect(x: 0, y: 0, width: s, height: s))
    let stripeCount = 7
    for k in 0..<stripeCount {
        let f = (CGFloat(k) + p) / CGFloat(stripeCount)               // 0 = sun middle, 1 = bottom
        let y = center.y - f * r
        let h = 4 + f * r * 0.2
        cut.addRect(CGRect(x: center.x - r, y: y - h / 2, width: 2 * r, height: h))
    }
    ctx.addPath(cut)
    ctx.clip(using: .evenOdd)
    ctx.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    ctx.clip()
    let sun = CGGradient(colorsSpace: space, colors: [rgb(0xFF4F8B), rgb(0xFF9A5A), rgb(0xFFE38A)] as CFArray,
                         locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(sun, start: CGPoint(x: 0, y: center.y - r), end: CGPoint(x: 0, y: center.y + r), options: [])
    ctx.restoreGState()

    // Mountains.
    func mountains(_ points: [(CGFloat, CGFloat)], _ color: CGColor) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: horizon))
        for (x, y) in points { path.addLine(to: CGPoint(x: x * s, y: horizon + y * s)) }
        path.addLine(to: CGPoint(x: s, y: horizon))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()
    }
    mountains([(0, 0.08), (0.12, 0.17), (0.24, 0.06), (0.36, 0.14), (0.45, 0.05), (0.62, 0.12), (0.78, 0.04),
               (0.9, 0.16), (1, 0.09)], rgb(0x3A1656))
    mountains([(0, 0.03), (0.18, 0.09), (0.3, 0.02), (0.5, 0.07), (0.66, 0.01), (0.84, 0.08), (1, 0.03)], rgb(0x22093A))

    // Ground and a perspective grid rolling toward the viewer.
    let ground = CGGradient(colorsSpace: space, colors: [rgb(0x0B0418), rgb(0x1E0A33)] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 0, y: 0, width: s, height: horizon))
    ctx.drawLinearGradient(ground, start: .zero, end: CGPoint(x: 0, y: horizon), options: [])
    for (width, alpha) in [(CGFloat(9), CGFloat(0.18)), (2.5, 0.9)] {
        ctx.setStrokeColor(rgb(0xFF3FD0, alpha))
        ctx.setLineWidth(width)
        for i in 0..<40 {
            let z = CGFloat(i) + 1 - p
            guard z > 0.05 else { continue }
            let y = horizon - horizon * 0.55 / z
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: s, y: y))
        }
        for k in -14...14 {
            ctx.move(to: CGPoint(x: s / 2, y: horizon))
            ctx.addLine(to: CGPoint(x: s / 2 + CGFloat(k) * s * 0.16, y: -horizon * 0.3))
        }
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Horizon glow.
    ctx.setFillColor(rgb(0xFF6FD8, 0.9))
    ctx.fill(CGRect(x: 0, y: horizon - 1.5, width: s, height: 3))
}

func makeCoverVideo(url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let size = 1080, fps: Int32 = 30, frames = 120                  // 4-second seamless loop
    var seed: UInt64 = 42
    func rand() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31)
    }
    let s = CGFloat(size)
    let stars = (0..<140).map { _ in
        Star(x: rand() * s, y: s * 0.55 + rand() * s * 0.45, size: 1.5 + rand() * 3, phase: rand(), speed: 1 + Int(rand() * 3))
    }

    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size, AVVideoHeightKey: size,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 16_000_000],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: size, kCVPixelBufferHeightKey as String: size,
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
        let ctx = FrameRenderer.makeContext(width: size, height: size, data: CVPixelBufferGetBaseAddress(buffer),
                                            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))!
        drawCover(ctx, size: s, p: CGFloat(i) / CGFloat(frames), stars: stars)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? ReelError.renderFailed }
}

// MARK: - README images

func scaled(_ image: CGImage, width: Int, height: Int) -> CGImage {
    let ctx = FrameRenderer.makeContext(width: width, height: height)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

func makeDocsImages(reel: URL) async throws {
    let asset = AVURLAsset(url: reel)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    // Still frame.
    let (still, _) = try await generator.image(at: CMTime(seconds: 9.0, preferredTimescale: 600))
    savePNG(scaled(still, width: 303, height: 540), to: docs.appendingPathComponent("frame.png"))

    // GIF: 4 s (one loop of the cover video) from the drop, 15 fps, 360×640.
    let gifURL = docs.appendingPathComponent("reel.gif")
    let fps = 15.0, start = 8.0, length = 4.0
    let count = Int(length * fps)
    let dest = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, count, nil)!
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps,
                                                      kCGImagePropertyGIFUnclampedDelayTime: 1 / fps]] as CFDictionary
    for i in 0..<count {
        let (image, _) = try await generator.image(at: CMTime(seconds: start + Double(i) / fps, preferredTimescale: 600))
        CGImageDestinationAddImage(dest, scaled(image, width: 360, height: 640), frameProps)
    }
    guard CGImageDestinationFinalize(dest) else { throw ReelError.renderFailed }
}

// MARK: - Main

let songURL = work.appendingPathComponent("Night Drive.wav")
let videoURL = work.appendingPathComponent("Night Drive.mov")
let reelURL = work.appendingPathComponent("Night Drive_reel.mp4")

try makeSong(url: songURL)
try await makeCoverVideo(url: videoURL)
print("made \(songURL.lastPathComponent) and \(videoURL.lastPathComponent)")

var style = ReelStyle()
style.backgroundFill = .cover
style.backgroundScale = 1.3
style.backgroundBlur = 45
style.backgroundDim = 0.45
style.played = RGBA(hex: "#FF5FA2")!          // picked from the sun with the eyedropper
style.imageScale = 1.0
let waveform = try WaveformAnalyzer.analyze(url: songURL)
let info = try await MediaLoader.loadVideoInfo(url: videoURL)
let job = ExportJob(audioURL: songURL, cover: .video(info), waveform: waveform, style: style, destination: reelURL)
let start = Date()
try await VideoExporter.export(job) { _ in }
print(String(format: "exported %@ in %.1f s", reelURL.lastPathComponent, Date().timeIntervalSince(start)))

try await makeDocsImages(reel: reelURL)
print("wrote docs/reel.gif and docs/frame.png")
