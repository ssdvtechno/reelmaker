import CoreGraphics
import CoreImage
import Foundation

/// Renders the reel background: a flat color, or an image (or video frame) scaled to fill the frame,
/// blurred and dimmed toward the background color. Shared by the preview (at a smaller size) and the exporter (1080×1920).
enum BackgroundRenderer {
    private static let ciContext = CIContext(options: [.workingColorSpace: FrameRenderer.colorSpace,
                                                       .cacheIntermediates: false])

    /// Aspect-fill rect for an image of `imageSize`, zoomed by `scale` and centered, in canvas pixels.
    static func fillRect(imageSize: CGSize, scale: Double) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return ReelCanvas.rect }
        let fill = max(ReelCanvas.size.width / imageSize.width, ReelCanvas.size.height / imageSize.height)
        let w = imageSize.width * fill * scale
        let h = imageSize.height * fill * scale
        return CGRect(x: (ReelCanvas.size.width - w) / 2, y: (ReelCanvas.size.height - h) / 2, width: w, height: h)
    }

    /// Background from `image` (a still or one video frame) at `width` × `height` pixels (a 9:16 size;
    /// canvas units are scaled to fit). Returns nil when the style uses a flat color or there is no image.
    static func makeImage(image: CGImage?, style: ReelStyle, width: Int, height: Int) -> CGImage? {
        guard style.backgroundFill != .color, let image,
              let ctx = FrameRenderer.makeContext(width: width, height: height) else { return nil }
        let k = CGFloat(width) / ReelCanvas.size.width
        let rect = fillRect(imageSize: CGSize(width: image.width, height: image.height), scale: style.backgroundScale)
        ctx.interpolationQuality = .high
        ctx.setFillColor(style.background.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // The rect is centered, so it is the same in y-up and y-down coordinates.
        ctx.draw(image, in: CGRect(x: rect.minX * k, y: rect.minY * k, width: rect.width * k, height: rect.height * k))
        guard var result = ctx.makeImage() else { return nil }

        let radius = style.backgroundBlur * Double(k)
        if radius >= 0.5 {
            let input = CIImage(cgImage: result)
            let blurred = input.clampedToExtent()
                .applyingGaussianBlur(sigma: radius / 2)
                .cropped(to: input.extent)
            if let out = ciContext.createCGImage(blurred, from: input.extent, format: .BGRA8,
                                                 colorSpace: FrameRenderer.colorSpace) {
                result = out
            }
        }

        guard style.backgroundDim > 0 else { return result }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(result, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(style.background.cgColor.copy(alpha: style.backgroundDim) ?? style.background.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? result
    }
}
