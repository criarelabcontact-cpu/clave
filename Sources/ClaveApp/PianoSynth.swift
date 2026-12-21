import AVFoundation
import Foundation

/// Som simples de piano: cada nota é uma senoide com três harmônicos que vai sumindo em um segundo e meio.
///
/// `noteOn` é chamado pela interface e `render` pela linha de áudio; a trava protege a lista de notas.
final class PianoSynth: @unchecked Sendable {
    private struct Voice {
        var frequency = 0.0
        var phase = 0.0
        var age = 0.0          // segundos desde que a nota começou
        var active = false
    }

    private static let voiceCount = 8
    private static let decaySeconds = 1.5
    private static let harmonics: [(multiple: Double, gain: Double)] = [(1, 1.0), (2, 0.45), (3, 0.2), (4, 0.08)]

    private let lock = NSLock()
    private var voices = [Voice](repeating: Voice(), count: voiceCount)
    let sampleRate: Double

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    func noteOn(midi: Int) {
        let frequency = 440 * pow(2, (Double(midi) - 69) / 12)
        lock.lock()
        defer { lock.unlock() }
        // Usa uma voz livre; se todas estiverem soando, troca a mais antiga.
        let index = voices.firstIndex { !$0.active }
            ?? voices.indices.max { voices[$0].age < voices[$1].age } ?? 0
        voices[index] = Voice(frequency: frequency, phase: 0, age: 0, active: true)
    }

    /// Escreve `frameCount` amostras em todos os canais de `buffers`.
    func render(frameCount: Int, buffers: UnsafeMutableAudioBufferListPointer) {
        guard let first = buffers.first, let output = first.mData?.assumingMemoryBound(to: Float.self) else { return }
        let step = 1 / sampleRate
        lock.lock()
        for frame in 0..<frameCount {
            var sample = 0.0
            for index in voices.indices where voices[index].active {
                let envelope = exp(-voices[index].age * 3 / Self.decaySeconds) * min(1, voices[index].age / 0.004)
                var value = 0.0
                for harmonic in Self.harmonics {
                    value += harmonic.gain * sin(voices[index].phase * harmonic.multiple)
                }
                sample += value * envelope * 0.16
                voices[index].phase += 2 * Double.pi * voices[index].frequency * step
                voices[index].age += step
                if voices[index].age > Self.decaySeconds * 2 { voices[index].active = false }
            }
            output[frame] = Float(sample)
        }
        lock.unlock()
        for buffer in buffers.dropFirst() {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            data.update(from: output, count: frameCount)
        }
    }
}
