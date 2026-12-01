import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: ReelModel
    var settings = StyleSettings()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                filesSection
                imageSection
                waveformSection
                backgroundSection
                Section {
                    Button("Restore default settings") { settings.restoreDefaults() }
                        .buttonStyle(.link)
                }
            }
            .formStyle(.grouped)

            Divider()
            exportPanel
                .padding(16)
        }
    }

    // MARK: Sections

    private var filesSection: some View {
        Section {
            fileRow(title: "Cover",
                    detail: model.isLoadingCover ? "Loading…" : model.cover.map(Self.describe),
                    action: model.chooseCover)
            fileRow(title: "Song",
                    detail: model.isAnalyzing ? "Analyzing…"
                        : model.audioURL.map { "\($0.lastPathComponent) · \(ScrubberView.format(model.duration))" },
                    action: model.chooseAudio)
        } header: {
            Text("Files")
        } footer: {
            if model.cover?.isVideo == true || model.backgroundMedia?.isVideo == true {
                Text("Videos loop for the length of the song and play without their own sound.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func fileRow(title: String, detail: String?, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail ?? "None — drop or choose a file")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("Choose…", action: action)
                .disabled(model.isExporting)
        }
    }

    private var imageSection: some View {
        Section("Cover") {
            LabeledContent("Scale") {
                HStack {
                    Slider(value: settings.$imageScale, in: ReelStyle.imageScaleRange)
                    Text("\(Int((settings.imageScale * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }
            HStack {
                Text("Drag the cover in the preview to move it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset position") { settings.resetPosition() }
            }
        }
    }

    private var waveformSection: some View {
        Section("Waveform") {
            colorRow("Played", hex: settings.$playedHex, fallback: ReelStyle.defaults.played, opacity: true)
            colorRow("Unplayed", hex: settings.$unplayedHex, fallback: ReelStyle.defaults.unplayed, opacity: true)
            LabeledContent("Position") {
                HStack {
                    Slider(value: rounded(settings.$waveCenterY, to: 1), in: ReelStyle.waveCenterRange)
                    Text(verbatim: "\(Int(settings.waveCenterY))")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }
            LabeledContent("Height") {
                HStack {
                    Slider(value: rounded(settings.$waveHeight, to: 2), in: ReelStyle.waveHeightRange)
                    Text(verbatim: "\(Int(settings.waveHeight))")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }
            Toggle("Playhead", isOn: settings.$showPlayhead)
        }
    }

    private var backgroundSection: some View {
        Section("Background") {
            Picker("Fill", selection: settings.$backgroundFill) {
                Text("Color").tag(BackgroundFill.color)
                Text("Cover").tag(BackgroundFill.cover)
                Text("File").tag(BackgroundFill.file)
            }
            .pickerStyle(.segmented)
            if settings.backgroundFill == .file {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Image or video")
                        Text(model.isLoadingBackground ? "Loading…"
                             : model.backgroundMedia.map(Self.describe) ?? "None — choose a file")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("Choose…") { model.chooseBackground() }
                        .disabled(model.isExporting)
                }
            }
            colorRow(settings.backgroundFill == .color ? "Color" : "Dim color",
                     hex: settings.$backgroundHex, fallback: ReelStyle.defaults.background, opacity: false)
            if settings.backgroundFill != .color {
                slider("Scale", value: settings.$backgroundScale, in: ReelStyle.backgroundScaleRange,
                       label: "\(Int((settings.backgroundScale * 100).rounded()))%")
                slider("Blur", value: rounded(settings.$backgroundBlur, to: 1), in: ReelStyle.backgroundBlurRange,
                       label: "\(Int(settings.backgroundBlur))")
                slider("Dim", value: settings.$backgroundDim, in: ReelStyle.backgroundDimRange,
                       label: "\(Int((settings.backgroundDim * 100).rounded()))%")
                if settings.backgroundFill == .cover && model.cover == nil {
                    Text("Fills the frame with the cover. Choose a cover to see it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// "name.mov · video 0:12.0" or "name.jpg".
    static func describe(_ visual: LoadedVisual) -> String {
        guard let video = visual.video else { return visual.url.lastPathComponent }
        return "\(visual.url.lastPathComponent) · video \(ScrubberView.format(video.duration))"
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                        label: String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range)
                Text(verbatim: label)
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
        }
    }

    /// Color well plus an eyedropper that picks a color from anywhere on screen, such as the cover image.
    private func colorRow(_ title: String, hex: Binding<String>, fallback: RGBA, opacity: Bool) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Button {
                    StyleSettings.sampleColor(into: hex, fallback: fallback)
                } label: {
                    Image(systemName: "eyedropper")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Pick \(title) color from screen")
                .help("Pick a color from the screen. Click a spot on the image in the preview.")
                ColorPicker(title, selection: StyleSettings.color(hex, fallback: fallback), supportsOpacity: opacity)
                    .labelsHidden()
            }
        }
    }

    /// Snaps slider values without the tick marks a `step:` slider draws on macOS.
    private func rounded(_ value: Binding<Double>, to step: Double) -> Binding<Double> {
        Binding(get: { value.wrappedValue },
                set: { value.wrappedValue = ($0 / step).rounded() * step })
    }

    // MARK: Export

    @ViewBuilder
    private var exportPanel: some View {
        if let progress = model.exportProgress {
            VStack(alignment: .leading, spacing: 8) {
                Text("Exporting… \(Int(progress * 100))%")
                    .font(.callout)
                HStack {
                    ProgressView(value: progress)
                    Button("Cancel", role: .cancel) { model.cancelExport() }
                }
            }
        } else {
            VStack(spacing: 10) {
                Button {
                    model.export(style: settings.style)
                } label: {
                    Text("Export…").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!model.canExport)

                if let url = model.lastExportURL {
                    HStack {
                        Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Show in Finder") { model.showLastExportInFinder() }
                    }
                    .font(.callout)
                }
            }
        }
    }
}
