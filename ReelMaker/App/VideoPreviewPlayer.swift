import AVFoundation
import CoreGraphics
import QuartzCore

/// A silent, looping video for the live preview, kept in step with the song's playhead.
/// Frames come out of an AVPlayerItemVideoOutput at preview size; `frame` holds the latest one.
@MainActor
final class VideoPreviewPlayer {
    let info: VideoInfo
    private(set) var frame: CGImage?
    private let player: AVPlayer
    private let output: AVPlayerItemVideoOutput
    private var seeking = false
    private var pendingSeek: Double?
    private var lastSeekTarget = -1.0

    private init(info: VideoInfo, player: AVPlayer, output: AVPlayerItemVideoOutput) {
        self.info = info
        self.player = player
        self.output = output
    }

    static func make(info: VideoInfo, maxSide: CGFloat = 720) async throws -> VideoPreviewPlayer {
        let asset = AVURLAsset(url: info.url)
        let composition: AVVideoComposition
        do {
            // Applies the track's rotation, the same way the exporter does.
            composition = try await AVVideoComposition.videoComposition(withPropertiesOf: asset)
        } catch {
            throw ReelError.videoUnreadable(info.url.lastPathComponent, error.localizedDescription)
        }
        let scale = min(1, maxSide / max(info.size.width, info.size.height))
        func even(_ v: CGFloat) -> Int { max(2, Int((v * scale / 2).rounded()) * 2) }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: even(info.size.width),
            kCVPixelBufferHeightKey as String: even(info.size.height),
        ])
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        let preview = VideoPreviewPlayer(info: info, player: player, output: output)
        preview.seek(to: 0, exact: true)
        return preview
    }

    /// Follows the song: plays along while the song plays, otherwise shows the frame at `time`.
    /// Returns true when a new frame arrived.
    func update(time: Double, playing: Bool) -> Bool {
        let d = info.duration
        let target = d > 0 ? max(time, 0).truncatingRemainder(dividingBy: d) : 0
        if playing {
            let now = player.currentTime().seconds
            var drift = abs(now - target)
            drift = min(drift, d - drift)              // across the loop point
            let atEnd = now >= d - 0.04
            if player.rate == 0 || drift > 0.15 || (atEnd && target < d - 0.1) {
                seek(to: target, exact: false)
                player.rate = 1
            }
            lastSeekTarget = -1
        } else {
            if player.rate != 0 { player.rate = 0 }
            if abs(lastSeekTarget - target) > 0.001 { seek(to: target, exact: true) }
        }

        let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: itemTime),
              let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil),
              let image = VideoFrameReader.makeImage(from: buffer) else { return false }
        frame = image
        return true
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func seek(to time: Double, exact: Bool) {
        lastSeekTarget = time
        if seeking { pendingSeek = time; return }
        seeking = true
        let tolerance = exact ? CMTime.zero : CMTime(value: 1, timescale: 20)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in self?.seekFinished() }
        }
    }

    private func seekFinished() {
        seeking = false
        if let next = pendingSeek {
            pendingSeek = nil
            seek(to: next, exact: player.rate == 0)
        }
    }
}
