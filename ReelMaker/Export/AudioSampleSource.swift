import AVFoundation
import CoreMedia

/// Reads any AVAudioFile-supported format (WAV, AIFF, MP3, M4A, FLAC…) and hands out
/// 44.1 kHz stereo Float32 CMSampleBuffers for the AAC encoder.
final class AudioSampleSource {
    let duration: CMTime

    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let inputBuffer: AVAudioPCMBuffer
    private let chunk: AVAudioFrameCount = 8192
    private var framesOut: Int64 = 0
    private var inputDone = false
    private var readError: Error?

    init(url: URL, sampleRate: Double) throws {
        let name = url.lastPathComponent
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw ReelError.audioUnreadable(name, error.localizedDescription)
        }
        let input = file.processingFormat
        guard file.length > 0, input.sampleRate > 0 else { throw ReelError.audioEmpty(name) }

        guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: 2, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output),
              let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: chunk) else {
            throw ReelError.audioUnreadable(name, "Couldn't set up audio conversion.")
        }
        if input.channelCount == 1 { converter.channelMap = [0, 0] }   // mono → both channels
        if input.channelCount > 2 { converter.downmix = true }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        self.converter = converter
        self.outputFormat = output
        self.inputBuffer = buffer

        // Exact source duration; the video is cut to this.
        let rate = input.sampleRate
        if rate == rate.rounded(), rate <= Double(Int32.max) {
            duration = CMTime(value: file.length, timescale: CMTimeScale(rate))
        } else {
            duration = CMTime(seconds: Double(file.length) / rate, preferredTimescale: 1_000_000)
        }
    }

    /// Next converted buffer, or nil at the end of the file.
    func nextSampleBuffer() throws -> CMSampleBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: chunk) else { return nil }
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { [self] packets, inputStatus in
            if inputDone || file.framePosition >= file.length {
                inputDone = true
                inputStatus.pointee = .endOfStream
                return nil
            }
            do {
                try file.read(into: inputBuffer, frameCount: min(packets, chunk))
            } catch {
                readError = error
                inputDone = true
                inputStatus.pointee = .endOfStream
                return nil
            }
            if inputBuffer.frameLength == 0 {
                inputDone = true
                inputStatus.pointee = .endOfStream
                return nil
            }
            inputStatus.pointee = .haveData
            return inputBuffer
        }
        if let readError { throw ReelError.exportFailed("Reading audio: \(readError.localizedDescription)") }
        if status == .error { throw ReelError.exportFailed("Audio conversion: \(error?.localizedDescription ?? "unknown error")") }
        guard out.frameLength > 0 else { return nil }

        let sample = try makeSampleBuffer(out, at: framesOut)
        framesOut += Int64(out.frameLength)
        return sample
    }

    private func makeSampleBuffer(_ buffer: AVAudioPCMBuffer, at frame: Int64) throws -> CMSampleBuffer {
        let rate = CMTimeScale(outputFormat.sampleRate)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                        presentationTimeStamp: CMTime(value: frame, timescale: rate),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var status = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                                          makeDataReadyCallback: nil, refcon: nil,
                                          formatDescription: outputFormat.formatDescription,
                                          sampleCount: CMItemCount(buffer.frameLength),
                                          sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                          sampleSizeEntryCount: 0, sampleSizeArray: nil,
                                          sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw ReelError.exportFailed("Couldn't create an audio sample (\(status)).") }
        status = CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault,
                                                                blockBufferMemoryAllocator: kCFAllocatorDefault,
                                                                flags: 0, bufferList: buffer.audioBufferList)
        guard status == noErr else { throw ReelError.exportFailed("Couldn't fill an audio sample (\(status)).") }
        return sample
    }
}
