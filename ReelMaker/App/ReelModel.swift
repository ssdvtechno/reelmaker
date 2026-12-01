import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// A loaded cover or background: a still image or a looping video.
@MainActor
struct LoadedVisual {
    let url: URL
    let still: CGImage?                 // full size (long side ≤ 2560), used for export
    let stillPreview: CGImage?          // small copy for the live preview
    let video: VideoInfo?
    let player: VideoPreviewPlayer?

    var isVideo: Bool { video != nil }
    var size: CGSize {
        if let video { return video.size }
        return still.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }
    /// What the preview shows right now (the still, or the latest video frame).
    var previewFrame: CGImage? { stillPreview ?? player?.frame }
    var exportVisual: Visual? {
        if let video { return .video(video) }
        return still.map { .image($0) }
    }
}

enum VisualSlot { case cover, background }

/// Loaded media, scrub position and export state. Persistent style settings live in `StyleSettings`.
@MainActor
final class ReelModel: ObservableObject {
    @Published private(set) var cover: LoadedVisual?
    @Published private(set) var backgroundMedia: LoadedVisual?
    @Published private(set) var audioURL: URL?
    @Published private(set) var waveform: WaveformData?
    @Published private(set) var isLoadingCover = false
    @Published private(set) var isLoadingBackground = false
    @Published private(set) var isAnalyzing = false
    @Published var currentTime: Double = 0
    @Published var errorMessage: String?
    /// Bumped whenever a preview video delivers a new frame, so the preview redraws.
    @Published private(set) var videoFrameTick = 0

    @Published private(set) var exportProgress: Double?    // nil when not exporting
    @Published private(set) var lastExportURL: URL?
    private var exportTask: Task<Void, Never>?
    private var exportID = UUID()
    private var audioLoadID = UUID()
    private var coverLoadID = UUID()
    private var backgroundLoadID = UUID()
    private var videoTimer: Timer?

    // Song preview playback (see ReelModel+Playback.swift).
    @Published var isPlaying = false
    var player: AVAudioPlayer?
    var playbackTimer: Timer?

    // Cached image-background for the preview (rebuilt when the source frame or background settings change).
    private var previewBackground: (key: String, image: CGImage?)?

    var isExporting: Bool { exportProgress != nil }
    var duration: Double { waveform?.duration ?? 0 }
    var isLoadingMedia: Bool { isLoadingCover || isLoadingBackground }
    var canExport: Bool { cover != nil && waveform != nil && !isExporting && !isAnalyzing && !isLoadingMedia }

    /// The picture behind the cover in the preview for this style, before blur and dim.
    func backgroundSourceFrame(style: ReelStyle) -> CGImage? {
        switch style.backgroundFill {
        case .color: return nil
        case .cover: return cover?.previewFrame
        case .file: return backgroundMedia?.previewFrame
        }
    }

    /// The blurred/dimmed image or video background at preview size, or nil for a flat color.
    func previewBackground(style: ReelStyle) -> CGImage? {
        guard let source = backgroundSourceFrame(style: style) else { return nil }
        let key = "\(ObjectIdentifier(source))|\(style.backgroundFill)|\(style.backgroundScale)|\(style.backgroundBlur)|\(style.backgroundDim)|\(style.background.hex)"
        if let cached = previewBackground, cached.key == key { return cached.image }
        let image = BackgroundRenderer.makeImage(image: source, style: style, width: 540, height: 960)
        previewBackground = (key, image)
        return image
    }

    // MARK: Opening files

    static let visualTypes: [UTType] = [.jpeg, .png, .heic, .heif, .image, .quickTimeMovie, .mpeg4Movie, .movie]

    func open(_ urls: [URL]) {
        for url in urls {
            switch MediaKind(url: url) {
            case .image, .video: loadVisual(url, into: .cover)
            case .audio: loadAudio(url)
            case nil: errorMessage = "“\(url.lastPathComponent)” isn't a supported image (JPG, PNG, HEIC), video (MOV, MP4, M4V) or audio file (WAV, AIFF, MP3, M4A, FLAC)."
            }
        }
    }

    func chooseCover() {
        if let url = runOpenPanel(types: Self.visualTypes) { loadVisual(url, into: .cover) }
    }

    /// Returns true when the user picked a file.
    @discardableResult
    func chooseBackground() -> Bool {
        guard let url = runOpenPanel(types: Self.visualTypes) else { return false }
        loadVisual(url, into: .background)
        return true
    }

    func removeBackground() {
        backgroundLoadID = UUID()
        backgroundMedia?.player?.stop()
        backgroundMedia = nil
        updateVideoTimer()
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

    func loadVisual(_ url: URL, into slot: VisualSlot) {
        let id = UUID()
        switch slot {
        case .cover: coverLoadID = id; isLoadingCover = true
        case .background: backgroundLoadID = id; isLoadingBackground = true
        }
        func isCurrent() -> Bool { slot == .cover ? coverLoadID == id : backgroundLoadID == id }

        Task {
            defer {
                if isCurrent() {
                    if slot == .cover { isLoadingCover = false } else { isLoadingBackground = false }
                }
            }
            do {
                let loaded: LoadedVisual
                if MediaKind(url: url) == .video {
                    let info = try await MediaLoader.loadVideoInfo(url: url)
                    let player = try await VideoPreviewPlayer.make(info: info)
                    loaded = LoadedVisual(url: url, still: nil, stillPreview: nil, video: info, player: player)
                } else {
                    let (full, preview) = try await Task.detached(priority: .userInitiated) {
                        (try MediaLoader.loadImage(url: url, maxPixelSize: 2560),
                         try MediaLoader.loadImage(url: url, maxPixelSize: 1200))
                    }.value
                    loaded = LoadedVisual(url: url, still: full, stillPreview: preview, video: nil, player: nil)
                }
                guard isCurrent() else { loaded.player?.stop(); return }
                switch slot {
                case .cover:
                    cover?.player?.stop()
                    cover = loaded
                case .background:
                    backgroundMedia?.player?.stop()
                    backgroundMedia = loaded
                }
                updateVideoTimer()
            } catch {
                if isCurrent() { errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: Preview videos

    /// Runs a 60 Hz timer while any preview video is loaded, keeping it in step with the playhead.
    private func updateVideoTimer() {
        let hasVideo = cover?.player != nil || backgroundMedia?.player != nil
        if !hasVideo {
            videoTimer?.invalidate()
            videoTimer = nil
            return
        }
        guard videoTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.videoTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        videoTimer = timer
    }

    private func videoTick() {
        var changed = false
        for player in [cover?.player, backgroundMedia?.player] {
            if let player, player.update(time: currentTime, playing: isPlaying) { changed = true }
        }
        if changed { videoFrameTick &+= 1 }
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
        guard canExport, let coverVisual = cover?.exportVisual, let waveform, let audioURL else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = audioURL.deletingPathExtension().lastPathComponent + "_reel.mp4"
        panel.directoryURL = audioURL.deletingLastPathComponent()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let job = ExportJob(audioURL: audioURL, cover: coverVisual, backgroundFile: backgroundMedia?.exportVisual,
                            waveform: waveform, style: style, destination: destination)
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
