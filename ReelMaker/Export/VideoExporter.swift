import AVFoundation
import CoreVideo
import VideoToolbox

struct ExportJob {
    let audioURL: URL
    let cover: Visual
    /// Used when the style's background fill is `.file`.
    var backgroundFile: Visual?
    let waveform: WaveformData
    let style: ReelStyle
    let destination: URL

    init(audioURL: URL, cover: Visual, backgroundFile: Visual? = nil, waveform: WaveformData,
         style: ReelStyle, destination: URL) {
        self.audioURL = audioURL
        self.cover = cover
        self.backgroundFile = backgroundFile
        self.waveform = waveform
        self.style = style
        self.destination = destination
    }

    init(audioURL: URL, image: CGImage, waveform: WaveformData, style: ReelStyle, destination: URL) {
        self.init(audioURL: audioURL, cover: .image(image), waveform: waveform, style: style, destination: destination)
    }
}

/// Writes the reel with one AVAssetWriter: H.264 1080×1920 @ 30 fps + AAC 320 kbps 44.1 kHz.
enum VideoExporter {
    static let videoBitRate = 12_000_000
    static let audioBitRate = 320_000
    static let audioSampleRate = 44_100.0

    /// Exports to a temporary file and moves it to `job.destination` only on success.
    /// Cancel by cancelling the calling Task.
    static func export(_ job: ExportJob, progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("ReelMaker-\(UUID().uuidString).mp4")
        defer { try? fm.removeItem(at: temp) }

        let flag = CancelFlag()
        try await withTaskCancellationHandler {
            try await write(job, to: temp, flag: flag, progress: progress)
        } onCancel: {
            flag.cancel()
        }
        try Task.checkCancellation()

        do {
            if fm.fileExists(atPath: job.destination.path) {
                try fm.removeItem(at: job.destination)
            }
            try fm.moveItem(at: temp, to: job.destination)
        } catch {
            throw ReelError.exportFailed("Couldn't save to “\(job.destination.lastPathComponent)”: \(error.localizedDescription)")
        }
    }

    private static var videoSettings: [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: ReelCanvas.width,
            AVVideoHeightKey: ReelCanvas.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoEncoderSpecificationKey: [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                AVVideoExpectedSourceFrameRateKey: Int(ReelCanvas.fps),
                AVVideoMaxKeyFrameIntervalKey: Int(ReelCanvas.fps) * 2,
            ],
        ]
    }

    private static var audioSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: audioSampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: audioBitRate,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Constant,
        ]
    }

    private static func write(_ job: ExportJob, to url: URL, flag: CancelFlag,
                              progress: @escaping @Sendable (Double) -> Void) async throws {
        let cover = try await FrameSource.open(job.cover)
        let backgroundFile: FrameSource? = job.style.backgroundFill == .file
            ? try await job.backgroundFile.asyncMap { try await FrameSource.open($0) }
            : nil
        let renderer = try FrameRenderer(cover: cover, backgroundFile: backgroundFile,
                                         bars: job.waveform.bars, style: job.style)
        let audio = try AudioSampleSource(url: job.audioURL, sampleRate: audioSampleRate)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw ReelError.exportFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: ReelCanvas.width,
            kCVPixelBufferHeightKey as String: ReelCanvas.height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = false

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw ReelError.exportFailed("The encoder rejected the output settings.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw ReelError.exportFailed(writer.error?.localizedDescription ?? "Couldn't start writing.")
        }
        writer.startSession(atSourceTime: .zero)

        let duration = audio.duration
        let frameCount = max(1, Int((duration.seconds * Double(ReelCanvas.fps)).rounded(.up)))

        do {
            async let video: Void = writeVideo(input: videoInput, adaptor: adaptor, writer: writer,
                                               renderer: renderer, frameCount: frameCount,
                                               flag: flag, progress: progress)
            async let sound: Void = writeAudio(input: audioInput, writer: writer, source: audio, flag: flag)
            _ = try await (video, sound)
        } catch {
            writer.cancelWriting()
            throw flag.firstError ?? error
        }

        writer.endSession(atSourceTime: duration)     // video length == audio length
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw ReelError.exportFailed(writer.error?.localizedDescription ?? "The writer didn't finish.")
        }
    }

    private static func writeVideo(input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor,
                                   writer: AVAssetWriter, renderer: FrameRenderer, frameCount: Int,
                                   flag: CancelFlag, progress: @escaping @Sendable (Double) -> Void) async throws {
        let queue = DispatchQueue(label: "ReelMaker.video", qos: .userInitiated)
        let fps = ReelCanvas.fps
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            // AVFoundation objects are used only from `queue` from here on.
            nonisolated(unsafe) let input = input, adaptor = adaptor, writer = writer, renderer = renderer
            var frame = 0
            var finished = false
            func finish(_ error: Error?) {
                guard !finished else { return }
                finished = true
                input.markAsFinished()
                if let error {
                    flag.fail(error)
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
            input.requestMediaDataWhenReady(on: queue) {
                while !finished && input.isReadyForMoreMediaData {
                    if flag.isCancelled { finish(CancellationError()); return }
                    if frame >= frameCount { finish(nil); return }

                    var buffer: CVPixelBuffer?
                    guard let pool = adaptor.pixelBufferPool,
                          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                          let buffer else {
                        finish(ReelError.exportFailed("Couldn't allocate a video frame."))
                        return
                    }
                    CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                    CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                    CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)

                    autoreleasepool {
                        _ = renderer.render(time: Double(frame) / Double(fps), into: buffer)
                    }
                    let time = CMTime(value: CMTimeValue(frame), timescale: fps)
                    guard adaptor.append(buffer, withPresentationTime: time) else {
                        finish(writer.error ?? ReelError.exportFailed("The video encoder stopped."))
                        return
                    }
                    frame += 1
                    if frame % 15 == 0 || frame == frameCount {
                        progress(Double(frame) / Double(frameCount))
                    }
                }
                if writer.status == .failed {
                    finish(writer.error ?? ReelError.exportFailed("The writer failed."))
                }
            }
        }
    }

    private static func writeAudio(input: AVAssetWriterInput, writer: AVAssetWriter,
                                   source: AudioSampleSource, flag: CancelFlag) async throws {
        let queue = DispatchQueue(label: "ReelMaker.audio", qos: .userInitiated)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            // AVFoundation objects are used only from `queue` from here on.
            nonisolated(unsafe) let input = input, writer = writer, source = source
            var finished = false
            func finish(_ error: Error?) {
                guard !finished else { return }
                finished = true
                input.markAsFinished()
                if let error {
                    flag.fail(error)
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
            input.requestMediaDataWhenReady(on: queue) {
                while !finished && input.isReadyForMoreMediaData {
                    if flag.isCancelled { finish(CancellationError()); return }
                    do {
                        guard let sample = try source.nextSampleBuffer() else { finish(nil); return }
                        guard input.append(sample) else {
                            finish(writer.error ?? ReelError.exportFailed("The audio encoder stopped."))
                            return
                        }
                    } catch {
                        finish(error)
                        return
                    }
                }
                if writer.status == .failed {
                    finish(writer.error ?? ReelError.exportFailed("The writer failed."))
                }
            }
        }
    }
}

extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        guard let self else { return nil }
        return try await transform(self)
    }
}

/// Thread-safe cancel flag shared by the two writer queues. Remembers the first real error.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var error: Error?

    var isCancelled: Bool { lock.withLock { cancelled } }
    var firstError: Error? { lock.withLock { error } }

    func cancel() { lock.withLock { cancelled = true } }

    func fail(_ e: Error) {
        lock.withLock {
            if error == nil && !(e is CancellationError) { error = e }
            cancelled = true
        }
    }
}
