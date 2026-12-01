import AVFoundation
import CoreGraphics
import CoreVideo

/// Decodes a video front to back for the exporter and hands out the frame showing at a given
/// song time. The video loops: when the song time wraps past the end, reading starts over.
/// Not thread-safe; the exporter uses it from its single video queue.
final class VideoFrameReader {
    let duration: Double
    let size: CGSize
    private let asset: AVURLAsset
    private let tracks: [AVAssetTrack]
    private let composition: AVVideoComposition
    private var reader: AVAssetReader?
    private var output: AVAssetReaderVideoCompositionOutput?
    private var current: (time: Double, image: CGImage)?
    private var next: (time: Double, image: CGImage)?

    private init(asset: AVURLAsset, tracks: [AVAssetTrack], composition: AVVideoComposition, info: VideoInfo) {
        self.asset = asset
        self.tracks = tracks
        self.composition = composition
        self.duration = info.duration
        self.size = info.size
    }

    static func open(_ info: VideoInfo) async throws -> VideoFrameReader {
        let asset = AVURLAsset(url: info.url)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else { throw ReelError.videoUnreadable(info.url.lastPathComponent, "It has no video track.") }
            // Applies the track's rotation, so phone videos come out upright.
            let composition = try await AVVideoComposition.videoComposition(withPropertiesOf: asset)
            let reader = VideoFrameReader(asset: asset, tracks: tracks, composition: composition, info: info)
            try reader.restart()
            return reader
        } catch let error as ReelError {
            throw error
        } catch {
            throw ReelError.videoUnreadable(info.url.lastPathComponent, error.localizedDescription)
        }
    }

    /// The frame on screen at song time `t` (looped over the video's length).
    func frame(at t: Double) -> CGImage? {
        let vt = duration > 0 ? max(t, 0).truncatingRemainder(dividingBy: duration) : 0
        if let c = current, vt + 1e-6 < c.time { try? restart() }      // wrapped around: start over
        if current == nil {
            current = read()
            next = read()
        }
        while let n = next, n.time <= vt + 1e-6 {
            current = n
            next = read()
        }
        return current?.image
    }

    private func restart() throws {
        reader?.cancelReading()
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.videoComposition = composition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw ReelError.videoUnreadable(asset.url.lastPathComponent, "The video can't be decoded.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw ReelError.videoUnreadable(asset.url.lastPathComponent,
                                            reader.error?.localizedDescription ?? "The video can't be decoded.")
        }
        self.reader = reader
        self.output = output
        current = nil
        next = nil
    }

    private func read() -> (time: Double, image: CGImage)? {
        guard let sample = output?.copyNextSampleBuffer(),
              let buffer = CMSampleBufferGetImageBuffer(sample),
              let image = Self.makeImage(from: buffer) else { return nil }
        return (CMSampleBufferGetPresentationTimeStamp(sample).seconds, image)
    }

    /// Copies a BGRA pixel buffer into a CGImage.
    static func makeImage(from buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = FrameRenderer.makeContext(width: CVPixelBufferGetWidth(buffer),
                                                  height: CVPixelBufferGetHeight(buffer),
                                                  data: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        else { return nil }
        return ctx.makeImage()
    }
}

/// A cover or background picture as the exporter sees it.
enum FrameSource {
    case still(CGImage)
    case video(VideoFrameReader)

    static func open(_ visual: Visual) async throws -> FrameSource {
        switch visual {
        case .image(let image): return .still(image)
        case .video(let info): return .video(try await VideoFrameReader.open(info))
        }
    }

    var isVideo: Bool {
        if case .video = self { return true }
        return false
    }

    var size: CGSize {
        switch self {
        case .still(let image): return CGSize(width: image.width, height: image.height)
        case .video(let reader): return reader.size
        }
    }

    func image(at time: Double) -> CGImage? {
        switch self {
        case .still(let image): return image
        case .video(let reader): return reader.frame(at: time)
        }
    }
}
