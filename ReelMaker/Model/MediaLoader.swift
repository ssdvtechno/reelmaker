import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ReelError: LocalizedError {
    case imageUnreadable(String)
    case audioUnreadable(String, String)
    case audioEmpty(String)
    case renderFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .imageUnreadable(let name):
            return "Couldn't read the image “\(name)”. Use a JPG, PNG or HEIC file."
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
    case image, audio

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif"]
    static let audioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "flac", "caf"]

    init?(url: URL) {
        let ext = url.pathExtension.lowercased()
        if Self.imageExtensions.contains(ext) { self = .image; return }
        if Self.audioExtensions.contains(ext) { self = .audio; return }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) { self = .image }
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
}
