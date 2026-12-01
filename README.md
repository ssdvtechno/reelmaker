<p align="center">
  <img src="docs/icon.png" width="112" alt="Reel Maker icon">
</p>
<h1 align="center">Reel Maker</h1>
<p align="center">
  <b>Turn a cover image or video and a song into an Instagram-ready music video.</b><br>
  Drop in artwork (still or moving) and a track → Reel Maker renders a 1080×1920 vertical MP4 with a scrolling waveform under your image.
</p>
<p align="center">
  <a href="https://github.com/ssdvtechno/reelmaker/releases/latest"><img alt="Download" src="https://img.shields.io/github/v/release/ssdvtechno/reelmaker?label=download&color=b278ff"></a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-macOS%2014%2B-555">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-f05138">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>
<p align="center">
  <img src="docs/app.png" width="820" alt="Reel Maker window: a looping synthwave video as the cover, the same video blurred as the background, and the controls on the right">
</p>

## Features

- **Drag, drop, export.** Drop an image (JPG, PNG, HEIC) or a video (MOV, MP4, M4V) and a song (WAV, AIFF, MP3, M4A, FLAC) on the window, or use **Choose…**. You can also open files on the Dock icon or with **Open With → Reel Maker**.
- **Made for Reels, Stories and TikTok.** 1080×1920 (9:16), 30 fps, H.264 video at about 12 Mbps and AAC audio at 320 kbps / 44.1 kHz. The video is exactly as long as the song.
- **Waveform that hits.** 4 px bars at 25 per second, scrolling right to left at 150 px/s past a fixed playhead. Loudness is measured per bar (RMS → dB), normalized to the loudest part of the song, and curved so kicks and drops stand out.
- **Live preview with playback.** Press **▶** (or Space) to hear the song while the waveform scrolls, or scrub to any point and see exactly what the video will show there. The preview and the export use the same drawing code.
- **Adjust the look.** Drag the image to move it and scale it from 50 to 150%. Pick colors for played and unplayed bars and for the background, and set the waveform's position and height. You can also turn the playhead line on or off.
- **Colors straight from your artwork.** Every color has an eyedropper. Click it, then click any spot on the cover in the preview to use that color.
- **Video covers.** Use a video instead of a still. It plays without its own sound, loops for the length of the song and moves with the playhead in the preview, exactly as it will in the export.
- **Image and video backgrounds.** Set **Background → Fill** to **Cover** to fill the frame with your cover art, or to **File** to use a separate image or video. Scale it from 100 to 300%, blur it and dim it toward a color you pick.
- **Remembers your style.** Colors, position, scale and waveform settings are kept for next time.
- **Fast and native.** Only Apple frameworks (SwiftUI, AVFoundation, Core Graphics, Accelerate) and the Mac's hardware video encoder. A 3-minute song exports in well under a minute. No ffmpeg and no third-party code.

## What the video looks like

| Exported reel with a video cover (animated) | A single frame |
| --- | --- |
| <img src="docs/reel.gif" width="270" alt="Animated preview of an exported reel: a looping video cover over its own blurred copy, with the waveform scrolling underneath"> | <img src="docs/frame.png" width="270" alt="One frame of an exported reel"> |

This reel uses a 4-second looping video as the cover and the same video, scaled up, blurred and dimmed, as the background. The played color was picked from the sun with the eyedropper.

Played bars are left of the white playhead and unplayed bars are right of it. The bar under the playhead is the sound you're hearing at that moment.

## Download

Get **`ReelMaker-macOS.zip`** from **[Releases](https://github.com/ssdvtechno/reelmaker/releases/latest)**. Unzip it and drag **Reel Maker.app** into **Applications**.

It's one universal app that runs on Apple Silicon and Intel Macs with macOS 14 Sonoma or newer.

The app isn't notarized by Apple (that costs money), so the first launch shows a warning:

- Double-click **Reel Maker**, then click **Done** in the warning.
- Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Reel Maker.

Or run this once in Terminal:

```bash
xattr -dr com.apple.quarantine "/Applications/Reel Maker.app"
```

## Using it

1. Drop a cover image or video and a song on the window.
2. Drag the cover in the preview to position it, and use **Scale** to resize it.
3. Pick colors (the eyedropper takes them from your cover), choose a color, cover, or image/video file background, then set the waveform's **Position** and **Height**. Press **▶** (Space) to play the song in the preview, or drag the timeline to check the look at different points in the song.
4. Click **Export…** (⌘E) and choose where to save. The file name defaults to `<song name>_reel.mp4`.
5. When it's done, click **Show in Finder** and AirDrop the video to your phone or upload it.

The export runs in the background with a progress bar and a **Cancel** button. It writes to a temporary file first, so a cancelled or failed export never leaves a broken video behind.

## Build from source

Needs Xcode 16 or newer.

```bash
git clone https://github.com/ssdvtechno/reelmaker.git
cd reelmaker
open ReelMaker.xcodeproj        # then ⌘R
```

To build and install from Terminal:

```bash
xcodebuild -project ReelMaker.xcodeproj -scheme ReelMaker -configuration Release -archivePath build/ReelMaker.xcarchive archive
cp -R "build/ReelMaker.xcarchive/Products/Applications/Reel Maker.app" /Applications/
```

To run the export tests:

```bash
Tools/test-export.sh
```

The test generates a 10 s test tone (WAV 44.1 kHz stereo and FLAC 48 kHz mono), a test image and a 2.5 s test video, then exports reels with image and video covers and backgrounds. It checks that each video is 1080×1920 at 30 fps with the right number of frames, uses H.264 and AAC 320 kbps 44.1 kHz stereo, and is exactly as long as the audio. It also checks that cancelling works and that a bad file gives a clear error.

`Tools/make-docs.sh` regenerates the README demo: it draws the cover video, synthesizes the song, exports the reel and writes `docs/reel.gif` and `docs/frame.png`.

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`xcodegen generate`). The app icon is drawn in code by `swift Tools/make-icon.swift`.

### Project layout

```
ReelMaker/
├── App/            # app entry, ReelModel (loaded files, scrub time, export state), preview video player
├── Model/          # ReelStyle (settings + canvas geometry), MediaLoader (images, errors)
├── Waveform/       # WaveformAnalyzer: AVAudioFile → mono → RMS → dB → normalized bars (vDSP)
├── Rendering/      # WaveformDrawer (bar geometry), FrameRenderer (fast frame compositing),
│                   # BackgroundRenderer (fill/blur/dim), VideoFrameReader (looping video frames)
├── Export/         # VideoExporter (AVAssetWriter), AudioSampleSource (any format → 44.1 kHz)
└── Views/          # ContentView, PreviewView + scrubber, SidebarView, StyleSettings (@AppStorage)
Tools/              # export test, icon generator, README demo generator
```

### How the export stays fast

The background and cover are drawn once (when one is a video, only its frames are drawn per frame; a blurred video background is rendered at half size). The waveform is pre-rendered as two long strips of bars, one in the played color and one in the unplayed color, in tiles that are created as the playhead reaches them. Each frame copies the background and draws the matching slices of the two strips into a pixel buffer from the encoder's pool. The H.264 hardware encoder takes it from there. The audio is converted to 44.1 kHz stereo and encoded to AAC in the same AVAssetWriter.

## Privacy

Everything happens on your Mac. Reel Maker has no server, no accounts and no analytics, and it never uploads your files.

## License

[MIT](LICENSE)
