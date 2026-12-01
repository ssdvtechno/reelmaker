import AppKit
import SwiftUI

/// The user's last settings, remembered with @AppStorage. Any view can declare
/// `var settings = StyleSettings()` and stays in sync through UserDefaults.
struct StyleSettings: DynamicProperty {
    private static let d = ReelStyle.defaults

    @AppStorage("style.backgroundColor") var backgroundHex = d.background.hex
    @AppStorage("style.playedColor") var playedHex = d.played.hex
    @AppStorage("style.unplayedColor") var unplayedHex = d.unplayed.hex
    @AppStorage("style.imageScale") var imageScale = d.imageScale
    @AppStorage("style.imageOffsetX") var imageOffsetX = d.imageOffsetX
    @AppStorage("style.imageOffsetY") var imageOffsetY = d.imageOffsetY
    @AppStorage("style.waveCenterY") var waveCenterY = d.waveCenterY
    @AppStorage("style.waveHeight") var waveHeight = d.waveHeight
    @AppStorage("style.showPlayhead") var showPlayhead = d.showPlayhead
    @AppStorage("style.backgroundFill") var backgroundFill = d.backgroundFill
    @AppStorage("style.backgroundScale") var backgroundScale = d.backgroundScale
    @AppStorage("style.backgroundBlur") var backgroundBlur = d.backgroundBlur
    @AppStorage("style.backgroundDim") var backgroundDim = d.backgroundDim

    var style: ReelStyle {
        ReelStyle(background: RGBA(hex: backgroundHex) ?? Self.d.background,
                  played: RGBA(hex: playedHex) ?? Self.d.played,
                  unplayed: RGBA(hex: unplayedHex) ?? Self.d.unplayed,
                  imageScale: imageScale.clamped(to: ReelStyle.imageScaleRange),
                  imageOffsetX: imageOffsetX,
                  imageOffsetY: imageOffsetY,
                  waveCenterY: waveCenterY.clamped(to: ReelStyle.waveCenterRange),
                  waveHeight: waveHeight.clamped(to: ReelStyle.waveHeightRange),
                  showPlayhead: showPlayhead,
                  backgroundFill: backgroundFill,
                  backgroundScale: backgroundScale.clamped(to: ReelStyle.backgroundScaleRange),
                  backgroundBlur: backgroundBlur.clamped(to: ReelStyle.backgroundBlurRange),
                  backgroundDim: backgroundDim.clamped(to: ReelStyle.backgroundDimRange))
    }

    func resetPosition() {
        imageOffsetX = 0
        imageOffsetY = 0
    }

    func restoreDefaults() {
        let d = Self.d
        backgroundHex = d.background.hex
        playedHex = d.played.hex
        unplayedHex = d.unplayed.hex
        imageScale = d.imageScale
        imageOffsetX = d.imageOffsetX
        imageOffsetY = d.imageOffsetY
        waveCenterY = d.waveCenterY
        waveHeight = d.waveHeight
        showPlayhead = d.showPlayhead
        backgroundFill = d.backgroundFill
        backgroundScale = d.backgroundScale
        backgroundBlur = d.backgroundBlur
        backgroundDim = d.backgroundDim
    }

    /// Lets the user click anywhere on screen (e.g. the cover image in the preview) to pick a color.
    /// Keeps the current opacity, so a see-through "Unplayed" color stays see-through.
    static func sampleColor(into hex: Binding<String>, fallback: RGBA) {
        let sampler = NSColorSampler()
        activeSampler = sampler
        sampler.show { picked in
            activeSampler = nil
            guard let ns = picked?.usingColorSpace(.sRGB) else { return }
            let alpha = (RGBA(hex: hex.wrappedValue) ?? fallback).a
            hex.wrappedValue = RGBA(r: Double(ns.redComponent), g: Double(ns.greenComponent),
                                    b: Double(ns.blueComponent), a: alpha).hex
        }
    }

    private nonisolated(unsafe) static var activeSampler: NSColorSampler?

    /// Bridges a stored hex string to a ColorPicker.
    static func color(_ hex: Binding<String>, fallback: RGBA) -> Binding<Color> {
        Binding(
            get: { Color(cgColor: (RGBA(hex: hex.wrappedValue) ?? fallback).cgColor) },
            set: { hex.wrappedValue = RGBA($0).hex }
        )
    }
}

extension RGBA {
    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent),
                  b: Double(ns.blueComponent), a: Double(ns.alphaComponent))
    }

    var color: Color { Color(cgColor: cgColor) }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
