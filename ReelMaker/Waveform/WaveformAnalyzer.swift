import Accelerate
import AVFoundation

/// One value per bar (25 bars per second), already shaped to 0...1.
struct WaveformData: Sendable {
    let bars: [Float]
    let duration: Double
}

enum WaveformAnalyzer {
    static let barsPerSecond = 25.0
    static let dynamicRange: Float = 30      // dB mapped to 0...1
    static let referencePercentile = 0.995
    static let curve: Float = 1.6

    static func analyze(url: URL) throws -> WaveformData {
        let name = url.lastPathComponent
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw ReelError.audioUnreadable(name, error.localizedDescription)
        }

        let format = file.processingFormat            // Float32, deinterleaved
        let sampleRate = format.sampleRate
        let channels = Int(format.channelCount)
        let totalFrames = file.length
        guard totalFrames > 0, sampleRate > 0, channels > 0 else { throw ReelError.audioEmpty(name) }

        let duration = Double(totalFrames) / sampleRate
        let barCount = Int((duration * barsPerSecond).rounded(.up))
        func barStart(_ i: Int) -> Int64 { Int64((Double(i) * sampleRate / barsPerSecond).rounded(.down)) }

        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw ReelError.audioUnreadable(name, "Couldn't allocate an audio buffer.")
        }
        var mono = [Float](repeating: 0, count: Int(chunk))
        var meanSquares = [Float](repeating: 0, count: barCount)

        var position: Int64 = 0
        var bar = 0
        var barEnd = barStart(1)
        var sum: Float = 0
        var count = 0

        while file.framePosition < totalFrames && bar < barCount {
            do {
                try file.read(into: buffer, frameCount: chunk)
            } catch {
                throw ReelError.audioUnreadable(name, error.localizedDescription)
            }
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { throw ReelError.audioUnreadable(name, "Unsupported sample format.") }

            mono.withUnsafeMutableBufferPointer { m in
                let mp = m.baseAddress!
                // Mix to mono: average all channels.
                memcpy(mp, data[0], n * MemoryLayout<Float>.size)
                for c in 1..<channels {
                    vDSP_vadd(mp, 1, data[c], 1, mp, 1, vDSP_Length(n))
                }
                if channels > 1 {
                    var scale = 1 / Float(channels)
                    vDSP_vsmul(mp, 1, &scale, mp, 1, vDSP_Length(n))
                }
                // Sum of squares per bar.
                var offset = 0
                while offset < n && bar < barCount {
                    let take = min(Int(barEnd - (position + Int64(offset))), n - offset)
                    var s: Float = 0
                    vDSP_svesq(mp + offset, 1, &s, vDSP_Length(take))
                    sum += s
                    count += take
                    offset += take
                    if position + Int64(offset) == barEnd {
                        meanSquares[bar] = count > 0 ? sum / Float(count) : 0
                        bar += 1
                        barEnd = barStart(bar + 1)
                        sum = 0
                        count = 0
                    }
                }
            }
            position += Int64(n)
        }
        if bar < barCount && count > 0 { meanSquares[bar] = sum / Float(count) }

        return WaveformData(bars: shape(meanSquares), duration: duration)
    }

    /// mean square → dB → normalize to the 99.5th percentile over a 30 dB range → ^1.6.
    static func shape(_ meanSquares: [Float]) -> [Float] {
        let n = meanSquares.count
        guard n > 0 else { return [] }
        var n32 = Int32(n)
        let len = vDSP_Length(n)

        // dB = 10·log10(ms) == 20·log10(rms)
        var power = [Float](repeating: 0, count: n)
        var db = [Float](repeating: 0, count: n)
        var eps: Float = 1e-12
        vDSP_vsadd(meanSquares, 1, &eps, &power, 1, len)
        vvlog10f(&db, power, &n32)

        var ten: Float = 10
        var range = dynamicRange
        var lo: Float = 0, hi: Float = 1
        db.withUnsafeMutableBufferPointer { p in
            let d = p.baseAddress!
            vDSP_vsmul(d, 1, &ten, d, 1, len)
        }

        let sorted = db.sorted()
        let reference = sorted[Int(Double(n - 1) * referencePercentile)]
        guard reference > -100 else { return [Float](repeating: 0, count: n) }  // digital silence

        // (dB - (ref - range)) / range, clipped to 0...1
        var shift = dynamicRange - reference
        db.withUnsafeMutableBufferPointer { p in
            let d = p.baseAddress!
            vDSP_vsadd(d, 1, &shift, d, 1, len)
            vDSP_vsdiv(d, 1, &range, d, 1, len)
            vDSP_vclip(d, 1, &lo, &hi, d, 1, len)
        }

        let exponents = [Float](repeating: curve, count: n)
        var out = [Float](repeating: 0, count: n)
        vvpowf(&out, exponents, db, &n32)
        return out
    }
}
