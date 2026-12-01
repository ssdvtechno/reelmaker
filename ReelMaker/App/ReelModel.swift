import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Loaded media, scrub position and export state. Persistent style settings live in `StyleSettings`.
@MainActor
final class ReelModel: ObservableObject {
    @Published private(set) var imageURL: URL?
    @Published private(set) var image: CGImage?            // full size (long side ≤ 2560), used for export
    @Published private(set) var previewImage: CGImage?     // small copy for the live preview
    @Published private(set) var audioURL: URL?
    @Published private(set) var waveform: WaveformData?
    @Published private(set) var isLoadingImage = false
    @Published private(set) var isAnalyzing = false
    @Published var currentTime: Double = 0
    @Published var errorMessage: String?

    @Published private(set) var exportProgress: Double?    // nil when not exporting
    @Published private(set) var lastExportURL: URL?
    private var exportTask: Task<Void, Never>?
    private var exportID = UUID()
    private var audioLoadID = UUID()
    private var imageLoadID = UUID()

    // Song preview playback (see ReelModel+Playback.swift).
    @Published var isPlaying = false
    var player: AVAudioPlayer?
    var playbackTimer: Timer?

    var isExporting: Bool { exportProgress != nil }
    var duration: Double { waveform?.duration ?? 0 }
    var canExport: Bool { image != nil && waveform != nil && !isExporting && !isAnalyzing && !isLoadingImage }
    var imageSize: CGSize { image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero }

    // MARK: Opening files

    func open(_ urls: [URL]) {
        for url in urls {
            switch MediaKind(url: url) {
            case .image: loadImage(url)
            case .audio: loadAudio(url)
            case nil: errorMessage = "“\(url.lastPathComponent)” isn't a supported image (JPG, PNG, HEIC) or audio file (WAV, AIFF, MP3, M4A, FLAC)."
            }
        }
    }

    func chooseImage() {
        if let url = runOpenPanel(types: [.jpeg, .png, .heic, .heif, .image]) { loadImage(url) }
    }

    func chooseAudio() {
        let flac = UTType(filenameExtension: "flac") ?? .audio
        if let url = runOpenPanel(types: [.wav, .aiff, .mp3, .mpeg4Audio, flac, .audio]) { loadAudio(url) }
    }

    private func runOpenPanel(types: [UTType]) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    func loadImage(_ url: URL) {
        let id = UUID()
        imageLoadID = id
        isLoadingImage = true
        Task {
            defer { if imageLoadID == id { isLoadingImage = false } }
            do {
                let (full, preview) = try await Task.detached(priority: .userInitiated) {
                    (try MediaLoader.loadImage(url: url, maxPixelSize: 2560),
                     try MediaLoader.loadImage(url: url, maxPixelSize: 1200))
                }.value
                guard imageLoadID == id else { return }
                image = full
                previewImage = preview
                imageURL = url
            } catch {
                if imageLoadID == id { errorMessage = error.localizedDescription }
            }
        }
    }

    func loadAudio(_ url: URL) {
        let id = UUID()
        audioLoadID = id
        isAnalyzing = true
        Task {
            defer { if audioLoadID == id { isAnalyzing = false } }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try WaveformAnalyzer.analyze(url: url)
                }.value
                guard audioLoadID == id else { return }
                stopPlayback()
                player = nil
                waveform = data
                audioURL = url
                currentTime = min(data.duration * 0.25, 30)   // show a full waveform right away
            } catch {
                if audioLoadID == id { errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: Export

    func export(style: ReelStyle) {
        guard canExport, let image, let waveform, let audioURL else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = audioURL.deletingPathExtension().lastPathComponent + "_reel.mp4"
        panel.directoryURL = audioURL.deletingLastPathComponent()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let job = ExportJob(audioURL: audioURL, image: image, waveform: waveform, style: style, destination: destination)
        let id = UUID()
        exportID = id
        exportProgress = 0
        lastExportURL = nil

        exportTask = Task {
            do {
                try await VideoExporter.export(job) { value in
                    Task { @MainActor in
                        guard self.exportID == id, self.exportProgress != nil else { return }
                        self.exportProgress = value
                    }
                }
                guard exportID == id else { return }
                lastExportURL = destination
            } catch is CancellationError {
                // User cancelled; nothing to report.
            } catch {
                if exportID == id { errorMessage = error.localizedDescription }
            }
            if exportID == id {
                exportProgress = nil
                exportTask = nil
            }
        }
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    func showLastExportInFinder() {
        guard let url = lastExportURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
