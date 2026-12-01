import CoreGraphics

/// Bar geometry shared by the live preview and the export strips, so both look identical.
enum WaveformDrawer {
    static let barWidth: CGFloat = 4
    static let barGap: CGFloat = 2
    static let pitch: CGFloat = barWidth + barGap          // 6 px per bar
    static let pixelsPerSecond = 150.0                     // = 25 bars/s × 6 px
    static let minBarHeight: CGFloat = 2
    static let playheadWidth: CGFloat = 2

    /// x of bar 0's left edge at time `t`: the bar for time t sits at the playhead (x = 540).
    static func xOrigin(at time: Double) -> CGFloat {
        ReelCanvas.playheadX - CGFloat(time * pixelsPerSecond)
    }

    /// Bars whose rectangles intersect minX...maxX when bar i's left edge is at xOrigin + i·pitch.
    static func visibleRange(barCount: Int, xOrigin: CGFloat, minX: CGFloat, maxX: CGFloat) -> Range<Int> {
        let lo = Int(((minX - xOrigin - barWidth) / pitch).rounded(.down))
        let hi = Int(((maxX - xOrigin) / pitch).rounded(.up))
        let l = min(max(lo, 0), barCount)
        let h = min(max(hi, l), barCount)
        return l..<h
    }

    /// Mirrored, rounded bars centered on `centerY`. Bars are symmetric, so the path is the
    /// same in y-up and y-down coordinates.
    static func barsPath(amplitudes: [Float], range: Range<Int>, xOrigin: CGFloat,
                         centerY: CGFloat, maxHeight: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for i in range {
            let h = max(minBarHeight, CGFloat(amplitudes[i]) * maxHeight)
            let rect = CGRect(x: xOrigin + CGFloat(i) * pitch, y: centerY - h / 2, width: barWidth, height: h)
            let radius = min(barWidth / 2, h / 2)
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        }
        return path
    }

    /// The white playhead line (y-down canvas coordinates).
    static func playheadRect(style: ReelStyle) -> CGRect {
        let h = CGFloat(style.waveHeight) + 24
        return CGRect(x: ReelCanvas.playheadX - playheadWidth / 2,
                      y: CGFloat(style.waveCenterY) - h / 2,
                      width: playheadWidth, height: h)
    }
}
