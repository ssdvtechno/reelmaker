import SwiftUI

/// Live 9:16 preview, drawn in 1080×1920 canvas units and scaled to fit.
/// Uses the same bar geometry as the exporter (`WaveformDrawer`).
struct PreviewView: View {
    @ObservedObject var model: ReelModel
    var settings = StyleSettings()
    @State private var dragStart: CGPoint?

    var body: some View {
        let style = settings.style
        GeometryReader { geo in
            let scale = geo.size.width / CGFloat(ReelCanvas.width)
            let _ = model.videoFrameTick         // redraw when a preview video has a new frame
            Canvas { ctx, size in
                draw(in: &ctx, size: size, style: style)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(scale: scale))
            .overlay {
                if model.cover == nil || model.waveform == nil {
                    placeholder
                }
            }
        }
        .aspectRatio(CGFloat(ReelCanvas.width) / CGFloat(ReelCanvas.height), contentMode: .fit)
        .clipped()
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .help("Drag to move the cover")
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            if model.isAnalyzing || model.isLoadingCover {
                ProgressView().controlSize(.small)
            }
            Text(model.cover == nil && model.waveform == nil
                 ? "Drop an image or video and a song here"
                 : model.cover == nil ? "Drop an image or video here" : "Drop a song here")
        }
        .font(.callout)
        .foregroundStyle(.white.opacity(0.7))
        .padding(10)
        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
    }

    private func dragGesture(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard model.cover != nil, scale > 0 else { return }
                let start = dragStart ?? CGPoint(x: settings.imageOffsetX, y: settings.imageOffsetY)
                if dragStart == nil { dragStart = start }
                settings.imageOffsetX = (start.x + value.translation.width / scale).rounded()
                settings.imageOffsetY = (start.y + value.translation.height / scale).rounded()
            }
            .onEnded { _ in dragStart = nil }
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, style: ReelStyle) {
        let s = size.width / CGFloat(ReelCanvas.width)
        ctx.scaleBy(x: s, y: s)
        ctx.fill(Path(ReelCanvas.rect), with: .color(style.background.color))
        if let background = model.previewBackground(style: style) {
            ctx.draw(Image(decorative: background, scale: 1), in: ReelCanvas.rect)
        }

        if let cover = model.cover, let frame = cover.previewFrame {
            let rect = style.imageRect(imageSize: cover.size)
            ctx.draw(Image(decorative: frame, scale: 1), in: rect)
        }

        if let waveform = model.waveform {
            let xOrigin = WaveformDrawer.xOrigin(at: model.currentTime)
            let range = WaveformDrawer.visibleRange(barCount: waveform.bars.count, xOrigin: xOrigin,
                                                    minX: 0, maxX: CGFloat(ReelCanvas.width))
            let bars = Path(WaveformDrawer.barsPath(amplitudes: waveform.bars, range: range, xOrigin: xOrigin,
                                                    centerY: CGFloat(style.waveCenterY.rounded()),
                                                    maxHeight: CGFloat(style.waveHeight)))
            let split = ReelCanvas.playheadX
            var left = ctx
            left.clip(to: Path(CGRect(x: 0, y: 0, width: split, height: CGFloat(ReelCanvas.height))))
            left.fill(bars, with: .color(style.played.color))
            var right = ctx
            right.clip(to: Path(CGRect(x: split, y: 0, width: CGFloat(ReelCanvas.width) - split,
                                       height: CGFloat(ReelCanvas.height))))
            right.fill(bars, with: .color(style.unplayed.color))
        }

        if style.showPlayhead {
            ctx.fill(Path(WaveformDrawer.playheadRect(style: style)), with: .color(.white))
        }
    }
}

/// Time scrubber under the preview.
struct ScrubberView: View {
    @ObservedObject var model: ReelModel

    var body: some View {
        HStack(spacing: 10) {
            Button(action: model.togglePlayback) {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])
            .help(model.isPlaying ? "Pause (Space)" : "Play song from here (Space)")

            Text(Self.format(model.currentTime))
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)
            Slider(value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }),
                   in: 0...max(model.duration, 0.01))
            Text(Self.format(model.duration))
                .monospacedDigit()
                .frame(width: 56, alignment: .leading)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .disabled(model.waveform == nil)
        .frame(maxWidth: 520)
    }

    static func format(_ t: Double) -> String {
        let total = max(t, 0)
        let minutes = Int(total) / 60
        let seconds = total - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, seconds)
    }
}
