import AVFoundation
import Foundation

/// Sinais sintéticos com resposta conhecida, para testar a análise sem depender de músicas reais.
enum Synth {
    static func silence(seconds: Double, sampleRate: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * sampleRate))
    }

    static func sine(freq: Double, seconds: Double, sampleRate: Double, amplitude: Float) -> [Float] {
        let n = Int(seconds * sampleRate)
        let step = 2 * Double.pi * freq / sampleRate
        return (0..<n).map { amplitude * Float(sin(step * Double($0))) }
    }

    /// Bumbo sintético em cada batida, começando em t = 0.
    static func clickTrack(bpm: Double, seconds: Double, sampleRate: Double) -> [Float] {
        let n = Int(seconds * sampleRate)
        var out = [Float](repeating: 0, count: n)
        let kickLength = Int(0.18 * sampleRate)
        var kick = [Float](repeating: 0, count: kickLength)
        var phase = 0.0
        var noise: UInt32 = 12345
        for i in 0..<kickLength {
            let t = Double(i) / sampleRate
            let freq = 50 + 110 * exp(-t * 35)          // varredura de 160 Hz para 50 Hz
            phase += 2 * Double.pi * freq / sampleRate
            let body = sin(phase) * exp(-t * 18)
            noise = noise &* 1_664_525 &+ 1_013_904_223
            let click = (Double(noise >> 8) / Double(1 << 24) - 0.5) * exp(-t * 400)   // ataque
            kick[i] = Float(0.85 * body + 0.5 * click)
        }
        let interval = 60 / bpm
        var beat = 0
        while true {
            let start = Int((Double(beat) * interval * sampleRate).rounded())
            if start >= n { break }
            for i in 0..<min(kickLength, n - start) { out[start + i] += kick[i] }
            beat += 1
        }
        return out.map { max(-1, min(1, $0)) }
    }

    /// Acordes em sequência. Cada acorde é uma lista de notas MIDI, tocadas como dente de serra suave.
    static func chords(_ chords: [[Int]], secondsEach: Double, sampleRate: Double, detuneCents: Double = 0) -> [Float] {
        let per = Int(secondsEach * sampleRate)
        var out = [Float](repeating: 0, count: per * chords.count)
        let fade = Int(0.02 * sampleRate)
        for (c, notes) in chords.enumerated() {
            for note in notes {
                let freq = 440 * pow(2, (Double(note) - 69 + detuneCents / 100) / 12)
                for harmonic in 1...6 where freq * Double(harmonic) < sampleRate / 2 {
                    let step = 2 * Double.pi * freq * Double(harmonic) / sampleRate
                    let gain = 0.5 / Double(harmonic) / Double(notes.count)
                    for i in 0..<per {
                        out[c * per + i] += Float(gain * sin(step * Double(i)))
                    }
                }
            }
            for i in 0..<min(fade, per) {
                let g = Float(i) / Float(fade)
                out[c * per + i] *= g
                out[c * per + per - 1 - i] *= g
            }
        }
        return out
    }

    /// Grava um WAV de 32 bits em ponto flutuante, que guarda qualquer valor (inclusive inválidos).
    static func writeFloatWav(samples: [Float], sampleRate: Double) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clave-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("sinal-float.wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
        return url
    }

    /// Grava um WAV de 16 bits numa pasta temporária e devolve o caminho.
    static func writeWav(samples: [Float], sampleRate: Double, stereo: Bool = false, name: String? = nil) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clave-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name ?? "sinal.wav")
        let channels: AVAudioChannelCount = stereo ? 2 : 1
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let chunk = 1 << 16
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            for ch in 0..<Int(channels) {
                let dst = buffer.floatChannelData![ch]
                samples.withUnsafeBufferPointer { src in
                    dst.update(from: src.baseAddress! + offset, count: count)
                }
            }
            try file.write(from: buffer)
            offset += count
        }
        return url
    }
}
