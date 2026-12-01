import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ReelError: LocalizedError {
    case imageUnreadable(String)
    case videoUnreadable(String, String)
    case audioUnreadable(String, String)
    case audioEmpty(String)
    case renderFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .imageUnreadable(let name):
            return "Couldn't read the image “\(name)”. Use a JPG, PNG or HEIC file."
        case .videoUnreadable(let name, let reason):
            return "Couldn't read the video “\(name)”. Use a MOV, MP4 or M4V file.\n\n(\(reason))"
        case .audioUnreadable(let name, let reason):
            return "Couldn't read the audio file “\(name)”. Use WAV, AIFF, MP3, M4A or FLAC.\n\n(\(reason))"
        case .audioEmpty(let name):
            return "The audio file “\(name)” contains no audio."
        case .renderFailed:
            return "Couldn't create the drawing surface for the video frames."
        case .exportFailed(let reason):
            return "Export failed: \(reason)"
        }
    }
}

enum MediaKind {
    case image, video, audio

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    static let audioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "flac", "caf"]

    init?(url: URL) {
        let ext = url.pathExtension.lowercased()
        if Self.imageExtensions.contains(ext) { self = .image; return }
        if Self.videoExtensions.contains(ext) { self = .video; return }
        if Self.audioExtensions.contains(ext) { self = .audio; return }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .movie) { self = .video }
        else if type.conforms(to: .audio) { self = .audio }
        else { return nil }
    }
}

enum MediaLoader {
    /// Loads an image with its EXIF orientation applied, downsampled so the long side is at most `maxPixelSize`.
    static func loadImage(url: URL, maxPixelSize: Int) throws -> CGImage {
        let name = url.lastPathComponent
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ReelError.imageUnreadable(name)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ReelError.imageUnreadable(name)
        }
        return image
    }

    /// Reads a video's duration and upright size (rotation from phone videos applied).
    static func loadVideoInfo(url: URL) async throws -> VideoInfo {
        let name = url.lastPathComponent
        let asset = AVURLAsset(url: url)
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw ReelError.videoUnreadable(name, "It has no video track.")
            }
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            let duration = try await asset.load(.duration).seconds
            let upright = CGRect(origin: .zero, size: natural).applying(transform)
            let size = CGSize(width: abs(upright.width).rounded(), height: abs(upright.height).rounded())
            guard duration.isFinite, duration > 0.05, size.width > 0, size.height > 0 else {
                throw ReelError.videoUnreadable(name, "The video is empty.")
            }
            return VideoInfo(url: url, duration: duration, size: size)
        } catch let error as ReelError {
            throw error
        } catch {
            throw ReelError.videoUnreadable(name, error.localizedDescription)
        }
    }
}
