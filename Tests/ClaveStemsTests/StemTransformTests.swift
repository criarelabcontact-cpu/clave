import ClaveStems
import Foundation
import Testing

/// Ruído que sai igual a cada rodada.
func stemNoise(_ count: Int, seed: UInt32 = 7, amplitude: Float = 0.5) -> [Float] {
    var state = seed
    return (0..<count).map { _ in
        state = state &* 1_664_525 &+ 1_013_904_223
        return (Float(state >> 8) / Float(1 << 24) - 0.5) * 2 * amplitude
    }
}

struct StemTransformTests {
    static func spectrum(_ signal: [Float]) -> (real: [Float], imag: [Float], frames: Int) {
        let frames = StemTransform.frameCount(samples: signal.count)
        var real = [Float](repeating: 0, count: StemTransform.bins * frames)
        var imag = real
        StemTransform().forward(signal, count: signal.count, real: &real, imag: &imag)
        return (real, imag, frames)
    }

    static func close(_ value: Float, _ expected: Double, _ tolerance: Double = 1e-4) -> Bool {
        abs(Double(value) - expected) < tolerance * max(1, abs(expected))
    }

    @Test func frameCountFollowsTheHop() {
        #expect(StemTransform.frameCount(samples: 486_400) == 476)
        #expect(StemTransform.frameCount(samples: 1_024) == 2)
    }

    @Test func matchesTheDefinitionOnOneFrame() {
        let size = StemTransform.size
        let signal: [Float] = (0..<size).map { index in
            let time = Float(index) / Float(size)
            return 0.5 * sin(2 * .pi * 7 * time) + 0.25 * sin(2 * .pi * 100.3 * time) + (index > 1_000 ? 0.1 : 0)
        }
        let (real, imag, frames) = Self.spectrum(signal)
        #expect(frames == 5)
        // O quadro 2 começa na amostra 0 do sinal e cobre as 4 096.
        for bin in [0, 1, 7, 100, 2_048] {
            var re = 0.0, im = 0.0
            for index in 0..<size {
                let angle = -2 * Double.pi * Double(bin) * Double(index) / Double(size)
                re += Double(signal[index]) * cos(angle)
                im += Double(signal[index]) * sin(angle)
            }
            #expect(Self.close(real[bin * frames + 2], re / 64, 1e-3), "parte real do bin \(bin)")
            #expect(Self.close(imag[bin * frames + 2], im / 64, 1e-3), "parte imaginária do bin \(bin)")
        }
    }

    @Test func reflectsTheEdges() {
        let count = 8_192
        let signal = (0..<count).map { Float($0) / 10_000 }
        let (real, _, frames) = Self.spectrum(signal)
        // Quadro 0: cobre as posições −2 048…2 047, e as negativas espelham o começo.
        var start = 0.0
        for offset in 0..<4_096 { start += Double(signal[abs(offset - 2_048)]) }
        #expect(Self.close(real[0], start / 64, 1e-3))
        // Último quadro: as posições além do fim espelham o fim.
        let last = frames - 1
        var end = 0.0
        for offset in 0..<4_096 {
            var index = last * 1_024 - 2_048 + offset
            if index >= count { index = 2 * (count - 1) - index }
            end += Double(signal[index])
        }
        #expect(Self.close(real[last], end / 64, 1e-3))
    }

    @Test func roundTripGivesTheSignalBack() {
        let count = 486_400
        let signal = stemNoise(count)
        let (real, imag, frames) = Self.spectrum(signal)
        #expect(frames == 476)
        var back = [Float](repeating: 9, count: count)
        StemTransform().inverse(real: real, imag: imag, frames: frames, into: &back)
        var worst: Float = 0
        for index in 0..<count { worst = max(worst, abs(back[index] - signal[index])) }
        #expect(worst < 1e-4)
    }

    @Test func aSilentSignalStaysSilent() {
        let count = 16_384
        let (real, imag, frames) = Self.spectrum([Float](repeating: 0, count: count))
        #expect(real.allSatisfy { $0 == 0 } && imag.allSatisfy { $0 == 0 })
        var back = [Float](repeating: 9, count: count)
        StemTransform().inverse(real: real, imag: imag, frames: frames, into: &back)
        #expect(back.allSatisfy { $0 == 0 })
    }
}
