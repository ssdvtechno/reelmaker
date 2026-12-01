import CoreGraphics
import Foundation

/// A video file's basic facts. Videos loop to the length of the song and are always silent.
struct VideoInfo: Sendable {
    let url: URL
    let duration: Double
    /// Upright size in pixels (after the track's rotation).
    let size: CGSize
}

/// A picture for the cover or the background: a still image or a looping video.
enum Visual: @unchecked Sendable {
    case image(CGImage)
    case video(VideoInfo)
}
