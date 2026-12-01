// Draws the app icon and fills ReelMaker/Assets.xcassets/AppIcon.appiconset.
// Usage: swift Tools/make-icon.swift   (run from the repo root)

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("ReelMaker/Assets.xcassets/AppIcon.appiconset")
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Draws on a 1024 canvas (y-up), scaled to `size`.
func drawIcon(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(size) / 1024
    ctx.scaleBy(x: s, y: s)

    // macOS icon grid: 824×824 squircle-ish body centered with a soft shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(0x15101F))
    ctx.fillPath()
    ctx.restoreGState()

    // Background: deep violet → near black.
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: srgb, colors: [color(0x2A1B47), color(0x0B0812)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Soft glow behind the playhead.
    let glow = CGGradient(colorsSpace: srgb, colors: [color(0xB278FF, 0.38), color(0xB278FF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 470), endRadius: 380, options: [])

    // Vertical "phone" frame hint: a 9:16 rounded outline in the upper area holding an image tile.
    let tile = CGRect(x: 372, y: 600, width: 280, height: 220)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 34, cornerHeight: 34, transform: nil)
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let art = CGGradient(colorsSpace: srgb, colors: [color(0xFF8A4C), color(0xB278FF)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(art, start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    ctx.setFillColor(color(0xFFFFFF, 0.9))
    ctx.fillEllipse(in: CGRect(x: tile.midX - 52, y: tile.midY - 52, width: 104, height: 104))
    ctx.setFillColor(color(0x2A1B47))
    ctx.fillEllipse(in: CGRect(x: tile.midX - 13, y: tile.midY - 13, width: 26, height: 26))
    ctx.restoreGState()

    // Waveform: mirrored rounded bars, played (violet) left of the playhead, unplayed (grey) right.
    let heights: [CGFloat] = [70, 120, 210, 150, 90, 260, 330, 200, 120, 290, 180, 110, 230, 150, 80, 60]
    let barW: CGFloat = 30, gap: CGFloat = 18
    let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
    let x0 = 512 - total / 2
    let cy: CGFloat = 390
    let playhead: CGFloat = 512
    for (i, h) in heights.enumerated() {
        let x = x0 + CGFloat(i) * (barW + gap)
        let r = CGRect(x: x, y: cy - h / 2, width: barW, height: h)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
        ctx.setFillColor(x + barW / 2 < playhead ? color(0xB278FF) : color(0x6E6482, 0.75))
        ctx.fillPath()
    }
    // Playhead.
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fill(CGRect(x: playhead - 5, y: cy - 175, width: 10, height: 350))
    ctx.restoreGState()

    // Subtle top highlight on the body edge.
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(color(0xFFFFFF, 0.08))
    ctx.setLineWidth(3)
    ctx.strokePath()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, _ url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        writePNG(drawIcon(size: px), iconset.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconset.appendingPathComponent("Contents.json"))
let catalog = root.appendingPathComponent("ReelMaker/Assets.xcassets/Contents.json")
try #"{ "info" : { "author" : "xcode", "version" : 1 } }"#.data(using: .utf8)!.write(to: catalog)

// README icon.
try FileManager.default.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
writePNG(drawIcon(size: 1024), root.appendingPathComponent("docs/icon.png"))
print("icon written")
