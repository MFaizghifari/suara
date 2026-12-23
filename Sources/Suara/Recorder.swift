import AVFoundation

/// Captures mono 16 kHz Float32 audio from the default input device.
final class Recorder {
    private var engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private let lock = NSLock()

    private(set) var recording = false
    /// RMS level of the most recent audio block (0 when idle)
    private(set) var level: Float = 0

    func start() throws {
        guard !recording else { return }
        lock.lock()
        samples = []
        lock.unlock()
        do {
            try openEngine()
        } catch {
            // The engine caches the input device; swapping headsets or a
            // coreaudiod restart makes start() throw. Rebuild it and retry.
            engine = AVAudioEngine()
            try openEngine()
        }
        recording = true
    }

    private func openEngine() throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1,
                interleaved: false)
        else {
            throw NSError(
                domain: "Suara", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "audio format init failed"])
        }
        converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) {
            [weak self] buffer, _ in
            self?.consume(buffer, outputFormat: outputFormat)
        }
        engine.prepare()
        try engine.start()
    }

    private func consume(_ buffer: AVAudioPCMBuffer, outputFormat: AVAudioFormat) {
        guard let converter else { return }
        let ratio = 16000.0 / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)
        else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let channel = out.floatChannelData?[0]
        else { return }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        var sum: Float = 0
        for v in chunk { sum += v * v }
        level = (sum / Float(chunk.count)).squareRoot()
        lock.lock()
        samples.append(contentsOf: chunk)
        lock.unlock()
    }

    /// Audio captured so far without stopping the stream.
    func peek() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        recording = false
        level = 0
        lock.lock()
        defer { lock.unlock() }
        let out = samples
        samples = []
        return out
    }
}
