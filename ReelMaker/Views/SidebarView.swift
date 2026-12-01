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
                Section("Background") {
                    ColorPicker("Color",
                                selection: StyleSettings.color(settings.$backgroundHex, fallback: ReelStyle.defaults.background),
                                supportsOpacity: false)
                }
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
        Section("Files") {
            fileRow(title: "Image",
                    detail: model.isLoadingImage ? "Loading…" : model.imageURL?.lastPathComponent,
                    action: model.chooseImage)
            fileRow(title: "Song",
                    detail: model.isAnalyzing ? "Analyzing…"
                        : model.audioURL.map { "\($0.lastPathComponent) · \(ScrubberView.format(model.duration))" },
                    action: model.chooseAudio)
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
        Section("Image") {
            LabeledContent("Scale") {
                HStack {
                    Slider(value: settings.$imageScale, in: ReelStyle.imageScaleRange)
                    Text("\(Int((settings.imageScale * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }
            HStack {
                Text("Drag the image in the preview to move it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset position") { settings.resetPosition() }
            }
        }
    }

    private var waveformSection: some View {
        Section("Waveform") {
            ColorPicker("Played",
                        selection: StyleSettings.color(settings.$playedHex, fallback: ReelStyle.defaults.played),
                        supportsOpacity: true)
            ColorPicker("Unplayed",
                        selection: StyleSettings.color(settings.$unplayedHex, fallback: ReelStyle.defaults.unplayed),
                        supportsOpacity: true)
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
