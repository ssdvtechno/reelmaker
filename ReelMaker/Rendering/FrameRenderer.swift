import CoreGraphics
import CoreVideo
import Foundation

/// Fast frame compositor for export.
///
/// - The background + image are rendered once into a BGRA bitmap and memcpy'd into each frame.
/// - The waveform is pre-rendered as two long bar strips (played / unplayed colors), split into
///   tiles that are drawn lazily and dropped once the playhead has passed them (keeps memory low
///   for long songs). Each frame draws the visible slice of the played strip left of the
///   playhead and of the unplayed strip right of it.
final class FrameRenderer {
    static let tileWidth = 3072                    // multiple of the 6 px bar pitch
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private let style: ReelStyle
    private let bars: [Float]
    private let base: CGContext
    private let stripHeight: Int
    private let stripWidth: Int
    private let tileCount: Int
    private var playedTiles: [Int: CGImage] = [:]
    private var unplayedTiles: [Int: CGImage] = [:]

    private let width = ReelCanvas.width
    private let height = ReelCanvas.height

    init(image: CGImage?, bars: [Float], style: ReelStyle) throws {
        self.style = style
        self.bars = bars
        guard let base = Self.makeContext(width: ReelCanvas.width, height: ReelCanvas.height) else {
            throw ReelError.renderFailed
        }
        base.setFillColor(style.background.cgColor)
        base.fill(ReelCanvas.rect)
        if let image {
            base.interpolationQuality = .high
            let rect = style.imageRect(imageSize: CGSize(width: image.width, height: image.height))
            base.draw(image, in: ReelCanvas.toCG(rect))
        }
        self.base = base

        let h = Int(style.waveHeight.rounded(.up)) + 2
        stripHeight = h + (h % 2)                    // even, so the strip centers on a whole pixel
        stripWidth = bars.count * Int(WaveformDrawer.pitch)
        tileCount = (stripWidth + Self.tileWidth - 1) / Self.tileWidth
    }

    static func makeContext(width: Int, height: Int, data: UnsafeMutableRawPointer? = nil,
                            bytesPerRow: Int? = nil) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow ?? width * 4, space: colorSpace, bitmapInfo: bitmapInfo)
    }

    /// Renders frame at `time` straight into a BGRA pixel buffer.
    @discardableResult
    func render(time: Double, into pixelBuffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let dst = CVPixelBufferGetBaseAddress(pixelBuffer), let src = base.data else { return false }
        let dstRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let srcRow = base.bytesPerRow
        if dstRow == srcRow {
            memcpy(dst, src, srcRow * height)
        } else {
            for y in 0..<height {
                memcpy(dst + y * dstRow, src + y * srcRow, width * 4)
            }
        }
        guard let ctx = Self.makeContext(width: width, height: height, data: dst, bytesPerRow: dstRow) else {
            return false
        }
        drawOverlay(in: ctx, time: time)
        return true
    }

    /// Renders a frame as a CGImage (used by the test tool).
    func makeImage(time: Double) -> CGImage? {
        guard let ctx = Self.makeContext(width: width, height: height), let src = base.data, let dst = ctx.data else {
            return nil
        }
        memcpy(dst, src, base.bytesPerRow * height)
        drawOverlay(in: ctx, time: time)
        return ctx.makeImage()
    }

    private func drawOverlay(in ctx: CGContext, time: Double) {
        drawWaveform(in: ctx, time: time)
        if style.showPlayhead {
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(ReelCanvas.toCG(WaveformDrawer.playheadRect(style: style)))
        }
    }

    private func drawWaveform(in ctx: CGContext, time: Double) {
        guard tileCount > 0 else { return }
        let scroll = time * WaveformDrawer.pixelsPerSecond     // strip x under the playhead
        let playhead = Double(ReelCanvas.playheadX)
        let y = CGFloat(height) - CGFloat(style.waveCenterY.rounded()) - CGFloat(stripHeight) / 2
        ctx.interpolationQuality = .none

        for played in [true, false] {
            let clip = played
                ? CGRect(x: 0, y: 0, width: ReelCanvas.playheadX, height: CGFloat(height))
                : CGRect(x: ReelCanvas.playheadX, y: 0, width: CGFloat(width) - ReelCanvas.playheadX, height: CGFloat(height))
            let stripMin = Double(clip.minX) - playhead + scroll
            let stripMax = Double(clip.maxX) - playhead + scroll
            let first = max(0, Int((stripMin / Double(Self.tileWidth)).rounded(.down)))
            let last = min(tileCount - 1, Int((stripMax / Double(Self.tileWidth)).rounded(.down)))
            evictTiles(before: first, played: played)
            guard first <= last else { continue }

            ctx.saveGState()
            ctx.clip(to: clip)
            for k in first...last {
                guard let tile = tile(k, played: played) else { continue }
                let x = (playhead + Double(k * Self.tileWidth) - scroll).rounded()
                ctx.draw(tile, in: CGRect(x: CGFloat(x), y: y, width: CGFloat(tile.width), height: CGFloat(tile.height)))
            }
            ctx.restoreGState()
        }
    }

    private func tile(_ k: Int, played: Bool) -> CGImage? {
        if let cached = played ? playedTiles[k] : unplayedTiles[k] { return cached }
        let startX = k * Self.tileWidth
        let w = min(Self.tileWidth, stripWidth - startX)
        guard w > 0, let ctx = Self.makeContext(width: w, height: stripHeight) else { return nil }
        let xOrigin = -CGFloat(startX)
        let range = WaveformDrawer.visibleRange(barCount: bars.count, xOrigin: xOrigin, minX: 0, maxX: CGFloat(w))
        ctx.addPath(WaveformDrawer.barsPath(amplitudes: bars, range: range, xOrigin: xOrigin,
                                            centerY: CGFloat(stripHeight) / 2,
                                            maxHeight: CGFloat(style.waveHeight)))
        ctx.setFillColor(played ? style.played.cgColor : style.unplayed.cgColor)
        ctx.fillPath()
        let image = ctx.makeImage()
        if played { playedTiles[k] = image } else { unplayedTiles[k] = image }
        return image
    }

    private func evictTiles(before k: Int, played: Bool) {
        if played {
            playedTiles = playedTiles.filter { $0.key >= k }
        } else {
            unplayedTiles = unplayedTiles.filter { $0.key >= k }
        }
    }
}
