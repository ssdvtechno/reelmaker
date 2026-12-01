import AVFoundation
import Foundation

/// Plays the loaded song from the scrub position and moves the preview along with it.
extension ReelModel {
    func togglePlayback() {
        isPlaying ? pausePlayback() : startPlayback()
    }

    func startPlayback() {
        guard let audioURL, waveform != nil, !isPlaying else { return }
        if player?.url != audioURL {
            do {
                player = try AVAudioPlayer(contentsOf: audioURL)
                player?.prepareToPlay()
            } catch {
                errorMessage = ReelError.audioUnreadable(audioURL.lastPathComponent, error.localizedDescription)
                    .localizedDescription
                return
            }
        }
        guard let player else { return }
        if currentTime >= duration - 0.05 { currentTime = 0 }   // at the end: start over
        player.currentTime = currentTime
        player.play()
        isPlaying = true

        // .common mode keeps it ticking while the scrubber is being dragged.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.playbackTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        playbackTimer = timer
    }

    func pausePlayback() {
        player?.pause()
        stopPlayback()
    }

    /// Stops the timer and marks playback stopped (the player keeps its position).
    func stopPlayback() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        if player?.isPlaying == true { player?.pause() }
        isPlaying = false
    }

    /// Moves the playhead; while playing, the song jumps there too.
    func seek(to time: Double) {
        currentTime = min(max(time, 0), duration)
        if isPlaying { player?.currentTime = currentTime }
    }

    private func playbackTick() {
        guard let player else { stopPlayback(); return }
        if player.isPlaying {
            currentTime = min(player.currentTime, duration)
        } else {
            // Reached the end of the song.
            stopPlayback()
            currentTime = duration
        }
    }
}
