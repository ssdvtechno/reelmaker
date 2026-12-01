import CoreGraphics
import Foundation

/// Fixed output geometry. Layout values are in 1080×1920 canvas pixels with y pointing DOWN
/// (like the preview). Core Graphics bitmap contexts are y-up, so export code converts with `toCG`.
enum ReelCanvas {
    static let width = 1080
    static let height = 1920
    static let size = CGSize(width: 1080, height: 1920)
    static let rect = CGRect(origin: .zero, size: size)
    static let fps: Int32 = 30
    static let playheadX: CGFloat = 540
    static let defaultImageWidth: CGFloat = 838
    static let defaultImageTop: CGFloat = 140

    /// Converts a y-down canvas rect to a y-up Core Graphics rect.
    static func toCG(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height)
    }
}

/// A plain sRGB color that can be stored as a hex string.
struct RGBA: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// Accepts "#RRGGBB" or "#RRGGBBAA".
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        func c(_ shift: UInt64) -> Double { Double((v >> shift) & 0xFF) / 255 }
        if s.count == 6 {
            self.init(r: c(16), g: c(8), b: c(0), a: 1)
        } else {
            self.init(r: c(24), g: c(16), b: c(8), a: c(0))
        }
    }

    var hex: String {
        func c(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", c(r), c(g), c(b), c(a))
    }

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

enum BackgroundFill: String, CaseIterable, Sendable {
    case color, cover, file
}

/// Everything the user can adjust. Shared by the preview and the exporter.
struct ReelStyle: Equatable, Sendable {
    var background = RGBA(r: 0, g: 0, b: 0)
    var played = RGBA(hex: "#B278FF")!
    var unplayed = RGBA(r: 0x6E / 255.0, g: 0x64 / 255.0, b: 0x82 / 255.0, a: 0.67)
    /// 0.5 ... 1.5
    var imageScale: Double = 1
    /// Offset from the default position (centered, top at y = 140), canvas pixels.
    var imageOffsetX: Double = 0
    var imageOffsetY: Double = 0
    var waveCenterY: Double = 1520
    var waveHeight: Double = 240
    var showPlayhead = true
    /// What fills the frame behind the cover: a flat color, the cover itself, or a separate image/video file.
    /// Image and video fills are scaled to fill, blurred and dimmed.
    var backgroundFill: BackgroundFill = .color
    /// 1 = just fills the 9:16 frame; larger zooms in. Kept centered.
    var backgroundScale: Double = 1.2
    /// Gaussian blur radius in canvas pixels.
    var backgroundBlur: Double = 40
    /// Opacity of a background-color overlay on the image, 0 ... 0.9.
    var backgroundDim: Double = 0.35

    static let defaults = ReelStyle()

    static let backgroundScaleRange = 1.0...3.0
    static let backgroundBlurRange = 0.0...100.0
    static let backgroundDimRange = 0.0...0.9
    static let imageScaleRange = 0.5...1.5
    static let waveCenterRange = 100.0...1820.0
    static let waveHeightRange = 40.0...480.0

    /// Where the image goes, in y-down canvas coordinates. Scaling keeps the top-center anchored.
    func imageRect(imageSize: CGSize) -> CGRect {
        let aspect = imageSize.height > 0 ? imageSize.width / imageSize.height : 1
        let w = ReelCanvas.defaultImageWidth * imageScale
        let h = w / aspect
        return CGRect(x: ReelCanvas.playheadX - w / 2 + imageOffsetX,
                      y: ReelCanvas.defaultImageTop + imageOffsetY,
                      width: w, height: h)
    }
}
