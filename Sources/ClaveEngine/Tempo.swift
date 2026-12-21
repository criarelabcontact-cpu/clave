import Accelerate
import Foundation

/// Andamento da música e a posição das batidas.
public struct TempoResult: Codable, Sendable, Equatable {
    public let bpm: Double
    /// Instante da primeira batida, em segundos.
    public let firstBeat: Double
    /// De 0 (sem pulso claro) a 1 (pulso muito regular).
    public let confidence: Double

    public init(bpm: Double, firstBeat: Double, confidence: Double) {
        self.bpm = bpm
        self.firstBeat = firstBeat
        self.confidence = confidence
    }

    public var beatInterval: Double { 60 / bpm }

    public func beat(_ n: Int) -> Double { firstBeat + Double(n) * beatInterval }

    public func nearestBeat(to time: Double) -> Double {
        beat(Int(((time - firstBeat) / beatInterval).rounded()))
    }
}

public enum TempoDetector {
    /// Andamentos fora desta faixa são dobrados ou divididos por 2 até caberem nela.
    public static let preferredRange = 78.0..<156.0

    static let fftSize = 1_024
    static let hop = 256
    static let minimumSeconds = 8.0
    static let silenceRms: Float = 1e-4
    /// Abaixo disto, a regularidade dos ataques é fraca demais para chamar de batida.
    static let minimumPulseStrength = 0.08
    static let votingWindowSeconds = 30.0
    /// Centro e largura da preferência de andamento usada para desempatar (ver `tempoPreference`).
    /// Medido em 18/12/2026 em músicas do dono: nas de house, o andamento certo e dois terços dele
    /// empatam com 4 % de diferença; numa faixa de 94 BPM o certo ganha por 21 %. A curva larga
    /// (1 oitava) resolve o primeiro caso sem virar o segundo.
    static var preferenceCenterBpm = 125.0
    static var preferenceWidthOctaves = 1.0
    /// Média do quadrado do envelope abaixo da qual a janela é tratada como "sem ataques".
    static let minimumWindowEnergy = 0.01
    /// Correção, em quadros, entre o pico do envelope e o instante do ataque.
    /// Medida com bumbo sintético: zero.
    static let onsetLatencyFrames = 0.0

    public static func detect(samples: [Float], sampleRate: Double) -> TempoResult? {
        guard Double(samples.count) >= minimumSeconds * sampleRate else { return nil }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        guard rms > silenceRms else { return nil }

        let envelope = onsetEnvelope(samples: samples, sampleRate: sampleRate)
        let framesPerSecond = sampleRate / Double(hop)
        guard envelope.count > 16 else { return nil }

        // 1. Período aproximado: pente sobre a autocorrelação, dentro da faixa preferida.
        //    A música é cortada em janelas de 30 s e cada janela vota com a mesma força, seja ela
        //    cheia ou vazia. Assim ganha o andamento que dura mais, e não o do trecho mais barulhento.
        let longestLag = 60 * framesPerSecond / preferredRange.lowerBound
        let maxLag = min(envelope.count - 2, Int((4 * longestLag).rounded(.up)) + 2)
        guard maxLag > 8 else { return nil }

        var candidates: [Double] = []
        var candidate = preferredRange.lowerBound
        while candidate < preferredRange.upperBound {
            candidates.append(candidate)
            candidate += 0.1
        }

        let windowFrames = max(maxLag * 3, Int(votingWindowSeconds * framesPerSecond))
        var totals = [Double](repeating: 0, count: candidates.count)
        var windowsUsed = 0
        var start = 0
        while start < envelope.count {
            let end = min(envelope.count, start + windowFrames)
            // A última janela pode ser curta demais para medir; nesse caso ela já foi coberta pela anterior.
            if end - start > maxLag * 2 {
                let window = Array(envelope[start..<end])
                let correlation = (0...maxLag).map { autocorrelation(window, lag: $0) }
                // Janela sem ataques de verdade (silêncio, nota sustentada) não vota: nela só há ruído numérico.
                if correlation[0] > minimumWindowEnergy {
                    for (index, bpm) in candidates.enumerated() {
                        let lag = 60 * framesPerSecond / bpm
                        var score = 0.0
                        for multiple in 1...4 { score += interpolate(correlation, at: Double(multiple) * lag) }
                        totals[index] += score / (4 * correlation[0])
                    }
                    windowsUsed += 1
                }
            }
            if end == envelope.count { break }
            start += windowFrames / 2
        }
        // Um ritmo pontuado repete tão bem a cada batida e meia quanto a cada batida, e o pente não distingue
        // os dois. No empate, vale o andamento mais comum em música de pista (perto de 122 BPM).
        let preferred = candidates.indices.map { totals[$0] * tempoPreference(candidates[$0]) }
        guard windowsUsed > 0, let bestIndex = preferred.indices.max(by: { preferred[$0] < preferred[$1] }) else { return nil }
        let allScores = totals.map { $0 / Double(windowsUsed) }
        let bestScore = allScores[bestIndex]
        let bestBpm = candidates[bestIndex]
        guard bestScore >= minimumPulseStrength else { return nil }

        // 2. Refino: o pico da autocorrelação em 2, 4, 8… batidas dá o período com precisão crescente.
        var period = 60 * framesPerSecond / bestBpm
        var multiple = 2
        while Double(multiple) * period < Double(envelope.count) / 2 && multiple <= 256 {
            let expected = Double(multiple) * period
            let center = Int(expected.rounded())
            let lags = (center - 2)...(center + 2)
            let values = lags.map { autocorrelation(envelope, lag: $0) }
            guard let peakIndex = values.indices.max(by: { values[$0] < values[$1] }),
                  peakIndex > 0, peakIndex < values.count - 1, values[peakIndex] > 0 else { break }
            let left = values[peakIndex - 1], middle = values[peakIndex], right = values[peakIndex + 1]
            let denominator = left - 2 * middle + right
            let shift = denominator == 0 ? 0 : 0.5 * (left - right) / denominator
            period = (Double(lags.lowerBound + peakIndex) + shift) / Double(multiple)
            multiple *= 2
        }

        var refinedBpm = 60 * framesPerSecond / period
        while refinedBpm < preferredRange.lowerBound { refinedBpm *= 2 }
        while refinedBpm >= preferredRange.upperBound { refinedBpm /= 2 }
        // A maior parte da música eletrônica tem BPM inteiro; perto de um inteiro, assume o inteiro.
        refinedBpm = (refinedBpm * 100).rounded() / 100
        if abs(refinedBpm - refinedBpm.rounded()) <= 0.02 { refinedBpm = refinedBpm.rounded() }
        period = 60 * framesPerSecond / refinedBpm

        // 3. Fase: desloca a grade até as batidas caírem sobre os ataques.
        var bestPhase = 0.0
        var bestPhaseScore = -Double.infinity
        var phase = 0.0
        while phase < period {
            var score = 0.0
            var position = phase
            while position < Double(envelope.count - 1) {
                score += interpolate(envelope, at: position)
                position += period
            }
            if score > bestPhaseScore {
                bestPhaseScore = score
                bestPhase = phase
            }
            phase += 0.25
        }

        let interval = 60 / refinedBpm
        let anyBeat = (bestPhase + onsetLatencyFrames) / framesPerSecond
        let soundStart = startOfSound(samples: samples, sampleRate: sampleRate)
        let earliest = soundStart - 0.25 * interval
        var firstBeat = anyBeat + ((earliest - anyBeat) / interval).rounded(.up) * interval
        // Quando o som começa junto com o arquivo, a conta pode apontar uma batida antes do instante zero.
        // Essa batida não existe: a primeira é a seguinte. (Empurrar para zero deslocaria a grade inteira.)
        // A fase é medida com precisão de uns 2 quadros; até 30 ms antes do zero conta como "no zero".
        if firstBeat < -0.03 { firstBeat += interval }

        let sorted = allScores.sorted()
        let median = sorted[sorted.count / 2]
        let confidence = max(0, min(1, (bestScore - median) / max(bestScore, 1e-12)))
        return TempoResult(bpm: refinedBpm, firstBeat: max(0, firstBeat), confidence: confidence)
    }

    /// Peso de cada andamento candidato: 1 no centro, caindo dos dois lados (curva de sino em oitavas).
    static func tempoPreference(_ bpm: Double) -> Double {
        let octaves = log2(bpm / preferenceCenterBpm)
        return exp(-(octaves * octaves) / (2 * preferenceWidthOctaves * preferenceWidthOctaves))
    }

    /// Curva que sobe a cada ataque (bumbo, nota nova): fluxo espectral em escala logarítmica,
    /// menos a média local.
    static func onsetEnvelope(samples: [Float], sampleRate: Double) -> [Double] {
        let half = fftSize / 2
        var previous = [Float](repeating: 0, count: half)
        var current = [Float](repeating: 0, count: half)
        var difference = [Float](repeating: 0, count: half)
        var rising = [Float](repeating: 0, count: half)
        var flux = [Double](repeating: 0, count: Spectrum.frameCount(sampleCount: samples.count, hop: hop))
        var count = Int32(half)
        var zero: Float = 0

        Spectrum.forEachFrame(samples: samples, fftSize: fftSize, hop: hop) { index, magnitudes in
            vvlog1pf(&current, magnitudes.baseAddress!, &count)
            current[0] = 0
            if index > 0 {
                vDSP_vsub(previous, 1, current, 1, &difference, 1, vDSP_Length(half))
                vDSP_vthr(difference, 1, &zero, &rising, 1, vDSP_Length(half))   // só o que subiu
                var sum: Float = 0
                vDSP_sve(rising, 1, &sum, vDSP_Length(half))
                flux[index] = Double(sum)
            }
            swap(&previous, &current)
        }

        let radius = max(1, Int((0.4 * sampleRate / Double(hop)).rounded()))
        return subtractLocalMean(flux, radius: radius)
    }

    /// Tira de cada ponto a média dos vizinhos (`radius` para cada lado) e corta o que ficar negativo.
    /// Sobra só o que se destaca do entorno: os ataques.
    static func subtractLocalMean(_ values: [Double], radius: Int) -> [Double] {
        var prefix = [Double](repeating: 0, count: values.count + 1)
        for i in 0..<values.count { prefix[i + 1] = prefix[i] + values[i] }
        return values.indices.map { i in
            let low = max(0, i - radius), high = min(values.count, i + radius + 1)
            let mean = (prefix[high] - prefix[low]) / Double(high - low)
            return max(0, values[i] - mean)
        }
    }

    /// Autocorrelação sem viés: média do produto do envelope com ele mesmo deslocado.
    static func autocorrelation(_ values: [Double], lag: Int) -> Double {
        guard lag >= 0, lag < values.count else { return 0 }
        let count = values.count - lag
        var result = 0.0
        values.withUnsafeBufferPointer { pointer in
            vDSP_dotprD(pointer.baseAddress!, 1, pointer.baseAddress! + lag, 1, &result, vDSP_Length(count))
        }
        return result / Double(count)
    }

    static func interpolate(_ values: [Double], at position: Double) -> Double {
        guard position >= 0, position < Double(values.count - 1) else { return 0 }
        let index = Int(position)
        let fraction = position - Double(index)
        return values[index] * (1 - fraction) + values[index + 1] * fraction
    }

    /// Primeiro instante em que o som passa de −50 dB.
    static func startOfSound(samples: [Float], sampleRate: Double) -> Double {
        let threshold: Float = 0.00316
        let index = samples.firstIndex { abs($0) > threshold } ?? 0
        return Double(index) / sampleRate
    }
}
