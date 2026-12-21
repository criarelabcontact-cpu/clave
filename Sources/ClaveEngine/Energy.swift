import Accelerate
import Foundation

/// Energia de 1 a 10: quanto a música "empurra" a pista.
///
/// A nota junta o que se ouve numa música "forte": volume, batida bem marcada e peso dos graves.
/// O BPM e o brilho entram com um peso pequeno.
public enum EnergyMeter {
    static let silenceRms: Float = 1e-4
    /// Aumento mínimo do espectro para contar como ataque, mesmo em música muito calma.
    static let onsetFloor = 2.0

    // Pesos de cada ingrediente na nota final. Somam 1.
    // Calibrados em 18/12/2026 com 16 arquivos do dono: narração e notas soltas ficam em 1–3,
    // trilhas calmas em 4–5, pop em 6–7 e música eletrônica de pista em 7–9.
    static var loudnessWeight = 0.40
    static var pulseWeight = 0.30
    static var bassWeight = 0.15
    static var tempoWeight = 0.10
    static var brightnessWeight = 0.05

    // Faixas em que cada ingrediente vai de 0 a 1.
    static var loudnessRangeDb = -26.0...(-8.0)
    static var pulseRange = 0.05...0.55
    static var bassRange = 0.10...0.80
    static var tempoRangeBpm = 90.0...150.0
    static var brightnessRangeHz = 200.0...1_200.0
    /// Expoente da curva que leva a nota (0 a 1) ao nível (1 a 10).
    static var levelCurve = 1.7

    /// `nil` quando o áudio é silêncio.
    public static func level(samples: [Float], sampleRate: Double, bpm: Double?) -> Int? {
        guard !samples.isEmpty else { return nil }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        guard rms > silenceRms else { return nil }
        let duration = Double(samples.count) / sampleRate
        return levels(samples: samples, sampleRate: sampleRate, bpm: bpm, boundaries: [0, duration]).first
    }

    /// Um nível para cada trecho entre limites vizinhos (em segundos). Trecho mudo recebe 1.
    public static func levels(samples: [Float], sampleRate: Double, bpm: Double?, boundaries: [Double]) -> [Int] {
        breakdowns(samples: samples, sampleRate: sampleRate, bpm: bpm, boundaries: boundaries).map { $0?.level ?? 1 }
    }

    /// Os ingredientes da nota de energia da música inteira. `nil` em silêncio.
    public static func breakdown(samples: [Float], sampleRate: Double, bpm: Double?) -> EnergyBreakdown? {
        guard !samples.isEmpty else { return nil }
        let duration = Double(samples.count) / sampleRate
        return breakdowns(samples: samples, sampleRate: sampleRate, bpm: bpm, boundaries: [0, duration]).first ?? nil
    }

    /// Os ingredientes de cada trecho; `nil` para trecho mudo ou vazio.
    static func breakdowns(samples: [Float], sampleRate: Double, bpm: Double?, boundaries: [Double]) -> [EnergyBreakdown?] {
        guard boundaries.count >= 2, !samples.isEmpty else { return [] }
        let duration = Double(samples.count) / sampleRate
        let frames = BandFrames(samples: samples, sampleRate: sampleRate)
        let radius = max(1, Int((0.4 * frames.framesPerSecond).rounded()))
        let envelope = TempoDetector.subtractLocalMean(frames.flux, radius: radius)
        let onsets = onsetFrames(envelope)

        return zip(boundaries, boundaries.dropFirst()).map { rawStart, rawEnd in
            let start = max(0, min(duration, rawStart))
            let end = max(0, min(duration, rawEnd))
            let firstSample = Int(start * sampleRate)
            let lastSample = min(samples.count, Int(end * sampleRate))
            guard lastSample > firstSample else { return nil }

            var rms: Float = 0
            samples.withUnsafeBufferPointer {
                vDSP_rmsqv($0.baseAddress! + firstSample, 1, &rms, vDSP_Length(lastSample - firstSample))
            }
            guard rms > silenceRms else { return nil }

            let range = frames.frameRange(from: start, to: end)
            let onsetCount = onsets.filter { range.contains($0) }.count
            var lowPower = 0.0, totalPower = 0.0, weightedCentroid = 0.0
            for index in range {
                let framePower = Double(frames.low[index] + frames.mid[index] + frames.high[index])
                lowPower += Double(frames.low[index])
                totalPower += framePower
                weightedCentroid += Double(frames.centroidHz[index]) * framePower
            }
            let rmsDb = 20 * log10(Double(rms))
            let onsetsPerSecond = Double(onsetCount) / (end - start)
            let bassShare = totalPower > 0 ? lowPower / totalPower : 0
            let centroidHz = totalPower > 0 ? weightedCentroid / totalPower : 0
            let clarity = pulseClarity(envelope: envelope, range: range, framesPerSecond: frames.framesPerSecond, bpm: bpm)
            let total = score(
                rmsDb: rmsDb, onsetsPerSecond: onsetsPerSecond, bassShare: bassShare,
                centroidHz: centroidHz, pulseClarity: clarity, bpm: bpm)
            return EnergyBreakdown(
                rmsDb: rmsDb, onsetsPerSecond: onsetsPerSecond, bassShare: bassShare, centroidHz: centroidHz,
                pulseClarity: clarity, score: total, level: level(forScore: total))
        }
    }

    /// Da nota de 0 a 1 para o nível de 1 a 10. A curva deixa o 9 e o 10 para o que é forte de verdade.
    static func level(forScore score: Double) -> Int {
        max(1, min(10, 1 + Int((9 * pow(max(0, score), levelCurve)).rounded())))
    }

    /// Quanto os ataques se repetem no ritmo da batida: perto de 0 para fala ou som solto, perto de 1 para bumbo marcado.
    static func pulseClarity(envelope: [Double], range: Range<Int>, framesPerSecond: Double, bpm: Double?) -> Double {
        guard let bpm, bpm > 0 else { return 0 }
        let period = 60 * framesPerSecond / bpm
        let slice = Array(envelope[range])
        guard Double(slice.count) > 6 * period else { return 0 }
        let zero = TempoDetector.autocorrelation(slice, lag: 0)
        guard zero > 0 else { return 0 }
        // Compara a repetição "na batida" (1, 2, 3 e 4 batidas depois) com o ponto de menor repetição
        // dentro de uma batida. Com bumbo marcado a diferença é grande. Um som que só varia devagar
        // (uma nota longa, um drone) repete igual em qualquer distância e dá perto de zero.
        func correlation(at position: Double) -> Double {
            let lower = Int(position)
            let fraction = position - Double(lower)
            return TempoDetector.autocorrelation(slice, lag: lower) * (1 - fraction)
                + TempoDetector.autocorrelation(slice, lag: lower + 1) * fraction
        }
        var onBeat = 0.0
        for multiple in 1...4 { onBeat += correlation(at: Double(multiple) * period) }
        onBeat /= 4
        let lastLag = max(3, Int(period))
        let trough = (2...lastLag).map { TempoDetector.autocorrelation(slice, lag: $0) }.min() ?? 0
        return max(0, min(1, (onBeat - max(0, trough)) / zero))
    }

    /// Nota de 0 a 1 antes de virar o nível de 1 a 10.
    static func score(
        rmsDb: Double, onsetsPerSecond: Double, bassShare: Double, centroidHz: Double, pulseClarity: Double, bpm: Double?
    ) -> Double {
        let loudness = unit(rmsDb, in: loudnessRangeDb)
        let pulse = unit(pulseClarity, in: pulseRange)
        let bass = unit(bassShare, in: bassRange)
        let tempo = bpm.map { unit($0, in: tempoRangeBpm) } ?? 0
        let brightness = unit(centroidHz, in: brightnessRangeHz)
        return loudnessWeight * loudness + pulseWeight * pulse + bassWeight * bass
            + tempoWeight * tempo + brightnessWeight * brightness
    }

    /// Quadros em que há um ataque: picos do fluxo espectral acima de um piso que acompanha a própria música.
    static func onsetFrames(_ envelope: [Double]) -> [Int] {
        guard envelope.count > 4 else { return [] }
        let sorted = envelope.sorted()
        let high = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.98))]
        let threshold = max(onsetFloor, 0.2 * high)
        var result: [Int] = []
        for index in 2..<(envelope.count - 2) {
            let value = envelope[index]
            if value > threshold,
               value > envelope[index - 1], value >= envelope[index + 1],
               value > envelope[index - 2], value >= envelope[index + 2] {
                result.append(index)
            }
        }
        return result
    }

    static func unit(_ value: Double, in range: ClosedRange<Double>) -> Double {
        min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }
}

/// Os ingredientes da nota de energia, para explicar de onde ela veio.
public struct EnergyBreakdown: Codable, Sendable, Equatable {
    public let rmsDb: Double
    public let onsetsPerSecond: Double
    public let bassShare: Double
    public let centroidHz: Double
    public let pulseClarity: Double
    /// Nota de 0 a 1.
    public let score: Double
    /// Nível de 1 a 10.
    public let level: Int
}
