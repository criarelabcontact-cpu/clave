import Accelerate
import Foundation

/// Medidas tiradas a cada 23 ms da música, usadas pela energia e pelos cues:
/// potência nos graves, médios e agudos, brilho e quanto o som "subiu" desde o quadro anterior.
struct BandFrames {
    static let fftSize = 1_024
    static let hop = 512
    static let lowLimitHz = 150.0
    static let midLimitHz = 2_000.0

    let framesPerSecond: Double
    private(set) var low: [Float]
    private(set) var mid: [Float]
    private(set) var high: [Float]
    /// Centro de gravidade do espectro, em Hz. Quanto maior, mais brilhante o som.
    private(set) var centroidHz: [Float]
    /// Soma dos aumentos do espectro (em escala logarítmica) em relação ao quadro anterior.
    private(set) var flux: [Double]

    var count: Int { low.count }

    init(samples: [Float], sampleRate: Double) {
        framesPerSecond = sampleRate / Double(Self.hop)
        let frames = samples.isEmpty ? 0 : Spectrum.frameCount(sampleCount: samples.count, hop: Self.hop)
        low = [Float](repeating: 0, count: frames)
        mid = [Float](repeating: 0, count: frames)
        high = [Float](repeating: 0, count: frames)
        centroidHz = [Float](repeating: 0, count: frames)
        flux = [Double](repeating: 0, count: frames)
        guard frames > 0 else { return }

        let half = Self.fftSize / 2
        let binHz = sampleRate / Double(Self.fftSize)
        let lowEnd = min(half - 2, max(2, Int(Self.lowLimitHz / binHz)))       // última faixa dos graves
        let midEnd = min(half - 1, max(lowEnd + 1, Int(Self.midLimitHz / binHz)))

        var power = [Float](repeating: 0, count: half)
        var ramp = [Float](repeating: 0, count: half)
        var start: Float = 0
        var step: Float = 1
        vDSP_vramp(&start, &step, &ramp, 1, vDSP_Length(half))
        var previous = [Float](repeating: 0, count: half)
        var current = [Float](repeating: 0, count: half)
        var difference = [Float](repeating: 0, count: half)
        var rising = [Float](repeating: 0, count: half)
        var binCount = Int32(half)
        var zero: Float = 0

        var lowOut = low, midOut = mid, highOut = high, centroidOut = centroidHz, fluxOut = flux
        Spectrum.forEachFrame(samples: samples, fftSize: Self.fftSize, hop: Self.hop) { index, magnitudes in
            vDSP_vsq(magnitudes.baseAddress!, 1, &power, 1, vDSP_Length(half))
            power[0] = 0
            var lowSum: Float = 0, midSum: Float = 0, highSum: Float = 0, weighted: Float = 0
            power.withUnsafeBufferPointer { p in
                vDSP_sve(p.baseAddress! + 1, 1, &lowSum, vDSP_Length(lowEnd))
                vDSP_sve(p.baseAddress! + lowEnd + 1, 1, &midSum, vDSP_Length(midEnd - lowEnd))
                if half - midEnd - 1 > 0 {
                    vDSP_sve(p.baseAddress! + midEnd + 1, 1, &highSum, vDSP_Length(half - midEnd - 1))
                }
            }
            vDSP_dotpr(power, 1, ramp, 1, &weighted, vDSP_Length(half))
            let total = lowSum + midSum + highSum
            lowOut[index] = lowSum
            midOut[index] = midSum
            highOut[index] = highSum
            centroidOut[index] = total > 0 ? weighted / total * Float(binHz) : 0

            vvlog1pf(&current, magnitudes.baseAddress!, &binCount)
            current[0] = 0
            if index > 0 {
                vDSP_vsub(previous, 1, current, 1, &difference, 1, vDSP_Length(half))
                vDSP_vthr(difference, 1, &zero, &rising, 1, vDSP_Length(half))
                var sum: Float = 0
                vDSP_sve(rising, 1, &sum, vDSP_Length(half))
                fluxOut[index] = Double(sum)
            }
            swap(&previous, &current)
        }
        low = lowOut
        mid = midOut
        high = highOut
        centroidHz = centroidOut
        flux = fluxOut
    }

    /// Quadros que cobrem o intervalo de tempo dado.
    func frameRange(from start: Double, to end: Double) -> Range<Int> {
        let first = max(0, min(count, Int((start * framesPerSecond).rounded())))
        let last = max(first, min(count, Int((end * framesPerSecond).rounded())))
        return first..<last
    }
}
