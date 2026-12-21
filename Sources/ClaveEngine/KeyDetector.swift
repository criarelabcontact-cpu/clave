import Accelerate
import Foundation

public struct KeyResult: Codable, Sendable, Equatable {
    public let key: MusicalKey
    /// Distância entre o melhor tom e o segundo colocado, de 0 a 1.
    public let confidence: Double
    /// Quanto a música está acima (+) ou abaixo (−) da afinação padrão, em centésimos de semitom.
    public let tuningCents: Double

    public init(key: MusicalKey, confidence: Double, tuningCents: Double) {
        self.key = key
        self.confidence = confidence
        self.tuningCents = tuningCents
    }
}

public struct ChromaSummary: Codable, Sendable, Equatable {
    /// 12 valores que somam 1, começando em Dó.
    public let chroma: [Double]
    public let tuningCents: Double
}

public enum KeyDetector {
    static let fftSize = 8_192
    static let hop = 2_048
    static let minimumSeconds = 8.0
    static let silenceRms: Float = 1e-4
    static let lowestHz = 60.0
    static let highestHz = 2_000.0
    /// Picos abaixo desta fração do maior pico do quadro são ignorados.
    static let peakFloor: Float = 0.02
    /// Quadros com menos que esta fração da energia do quadro mais forte são ignorados.
    static let frameFloor = 0.01
    /// Expoente aplicado à magnitude de cada pico (1 = linear, 2 = energia).
    /// Com raiz quadrada (0,5) os harmônicos pesam demais e o tom escorrega para a quinta.
    static var magnitudePower = 1.0
    /// Cada pico também conta para as notas das quais ele pode ser harmônico (f/2, f/3, f/4),
    /// com peso decrescente. Isso devolve à fundamental a energia que os harmônicos espalham.
    static var harmonicCount = 4
    static var harmonicSlope = 0.6

    /// Quanto cada grau da escala pesa num tom maior e num menor.
    /// Valores iniciais no formato dos perfis medidos em música eletrônica (Faraldo e outros, 2016);
    /// a medição de precisão pode trocá-los.
    static var majorProfile: [Double] = [0.1652, 0.0475, 0.0829, 0.0669, 0.0999, 0.0927, 0.0529, 0.1316, 0.0522, 0.0744, 0.0694, 0.0643]
    static var minorProfile: [Double] = [0.1724, 0.0534, 0.0761, 0.1004, 0.0562, 0.0853, 0.0498, 0.1345, 0.0746, 0.0500, 0.0919, 0.0555]

    /// Empurrão a favor dos tons menores na hora de escolher. Em música eletrônica quase tudo é menor,
    /// e a terça (a nota que separa maior de menor) muitas vezes nem soa. Medido em 18/12/2026 em 126
    /// músicas do dono com tom gravado por outros programas: sem empurrão, 58 % iguais e 79 % iguais ou
    /// compatíveis na roda; com 0,10, 71 % e 91 %. Acima de 0,10 o ganho é pequeno.
    static var minorBias = 0.10

    /// Perfis clássicos de Krumhansl e Kessler (1982), guardados para comparação na medição.
    static let krumhanslMajor: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let krumhanslMinor: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    public static func detect(samples: [Float], sampleRate: Double) -> KeyResult? {
        guard let summary = chroma(samples: samples, sampleRate: sampleRate) else { return nil }
        return bestKey(for: summary.chroma, tuningCents: summary.tuningCents)
    }

    /// Quanto de cada uma das 12 notas (Dó, Dó#, … Si) soa na música, e a afinação medida.
    /// É a matéria-prima da escolha do tom; fica pública para medir e ajustar os perfis.
    public static func chroma(samples: [Float], sampleRate: Double) -> ChromaSummary? {
        guard Double(samples.count) >= minimumSeconds * sampleRate else { return nil }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        guard rms > silenceRms else { return nil }

        let peaks = spectralPeaks(samples: samples, sampleRate: sampleRate)
        guard !peaks.pitches.isEmpty else { return nil }
        let tuning = tuningCents(of: peaks)
        guard let values = chromagram(of: peaks, tuningCents: tuning) else { return nil }
        let total = values.reduce(0, +)
        guard total > 0 else { return nil }
        return ChromaSummary(chroma: values.map { $0 / total }, tuningCents: tuning)
    }

    // MARK: - Picos do espectro

    struct Peaks {
        /// Altura de cada pico em número MIDI fracionário (69 = Lá 440 Hz).
        var pitches: [Float] = []
        var magnitudes: [Float] = []
        /// Índice do primeiro pico de cada quadro; o último elemento fecha a lista.
        var frameStarts: [Int] = [0]
    }

    static func spectralPeaks(samples: [Float], sampleRate: Double) -> Peaks {
        var peaks = Peaks()
        let binHz = sampleRate / Double(fftSize)
        let firstBin = max(2, Int((lowestHz / binHz).rounded(.up)))
        let lastBin = min(fftSize / 2 - 2, Int(highestHz / binHz))
        guard lastBin > firstBin else { return peaks }

        Spectrum.forEachFrame(samples: samples, fftSize: fftSize, hop: hop) { _, magnitudes in
            var frameMax: Float = 0
            vDSP_maxv(magnitudes.baseAddress! + firstBin, 1, &frameMax, vDSP_Length(lastBin - firstBin + 1))
            if frameMax > 0 {
                let floor = frameMax * peakFloor
                for bin in firstBin...lastBin {
                    let middle = magnitudes[bin]
                    guard middle > floor, middle > magnitudes[bin - 1], middle >= magnitudes[bin + 1] else { continue }
                    // Parábola sobre o logaritmo dos três pontos: acha a frequência entre as faixas.
                    let a = log(Double(max(magnitudes[bin - 1], 1e-12)))
                    let b = log(Double(middle))
                    let c = log(Double(max(magnitudes[bin + 1], 1e-12)))
                    let denominator = a - 2 * b + c
                    let shift = denominator == 0 ? 0 : max(-0.5, min(0.5, 0.5 * (a - c) / denominator))
                    let hz = (Double(bin) + shift) * binHz
                    peaks.pitches.append(Float(69 + 12 * log2(hz / 440)))
                    peaks.magnitudes.append(middle)
                }
            }
            peaks.frameStarts.append(peaks.pitches.count)
        }
        return peaks
    }

    // MARK: - Afinação

    /// Desvio médio dos picos em relação ao semitom mais próximo, como média circular.
    static func tuningCents(of peaks: Peaks) -> Double {
        var sumSin = 0.0
        var sumCos = 0.0
        for (pitch, magnitude) in zip(peaks.pitches, peaks.magnitudes) {
            let deviation = Double(pitch) - Double(pitch).rounded()   // −0,5 … 0,5 semitom
            let angle = 2 * Double.pi * deviation
            sumSin += Double(magnitude) * sin(angle)
            sumCos += Double(magnitude) * cos(angle)
        }
        guard sumSin != 0 || sumCos != 0 else { return 0 }
        return atan2(sumSin, sumCos) / (2 * Double.pi) * 100
    }

    // MARK: - Cromagrama

    /// Quanto de cada uma das 12 notas soa na música, somando todas as oitavas.
    static func chromagram(of peaks: Peaks, tuningCents: Double) -> [Double]? {
        let frameCount = peaks.frameStarts.count - 1
        guard frameCount > 0 else { return nil }
        let (frames, energies) = frameChromas(of: peaks, tuningCents: tuningCents, harmonics: harmonicCount)
        return summary(frames: frames, energies: energies)
    }

    /// As 12 notas de cada quadro e a energia de cada um. `harmonics` diz quantas notas mais graves
    /// recebem parte de cada pico (1 = só a própria nota).
    static func frameChromas(of peaks: Peaks, tuningCents: Double, harmonics: Int) -> (frames: [[Double]], energies: [Double]) {
        let frameCount = max(0, peaks.frameStarts.count - 1)
        let offset = tuningCents / 100
        var frames = [[Double]](repeating: [Double](repeating: 0, count: 12), count: frameCount)
        var energies = [Double](repeating: 0, count: frameCount)

        for frame in 0..<frameCount {
            for index in peaks.frameStarts[frame]..<peaks.frameStarts[frame + 1] {
                let base = pow(Double(peaks.magnitudes[index]), magnitudePower)
                var harmonicWeight = 1.0
                for harmonic in 1...max(1, harmonics) {
                    // O pico pode ser o harmônico `harmonic` de uma nota mais grave.
                    let pitch = Double(peaks.pitches[index]) - offset - 12 * log2(Double(harmonic))
                    let nearest = pitch.rounded()
                    let distance = pitch - nearest
                    // Peso cheio no centro do semitom, zero na fronteira com o vizinho.
                    let closeness = cos(Double.pi * distance)
                    let weight = base * harmonicWeight * closeness * closeness
                    let pitchClass = ((Int(nearest) % 12) + 12) % 12
                    frames[frame][pitchClass] += weight
                    energies[frame] += weight
                    harmonicWeight *= harmonicSlope
                }
            }
        }
        return (frames, energies)
    }

    private static func summary(frames: [[Double]], energies: [Double]) -> [Double]? {
        let frameCount = frames.count
        guard let strongest = energies.max(), strongest > 0 else { return nil }
        var chroma = [Double](repeating: 0, count: 12)
        var used = 0
        for frame in 0..<frameCount where energies[frame] >= strongest * frameFloor {
            // Cada quadro entra normalizado, com peso pela raiz da energia:
            // trechos fortes contam mais, mas não apagam os fracos.
            let frameWeight = energies[frame].squareRoot() / energies[frame]
            for pitchClass in 0..<12 { chroma[pitchClass] += frames[frame][pitchClass] * frameWeight }
            used += 1
        }
        return used > 0 ? chroma : nil
    }

    // MARK: - Tom

    static func bestKey(for chroma: [Double], tuningCents: Double) -> KeyResult? {
        var scores: [(key: MusicalKey, score: Double)] = []
        for tonic in 0..<12 {
            let rotated = (0..<12).map { chroma[($0 + tonic) % 12] }
            scores.append((MusicalKey(tonic: tonic, isMinor: false), correlation(rotated, majorProfile)))
            scores.append((MusicalKey(tonic: tonic, isMinor: true), correlation(rotated, minorProfile) + minorBias))
        }
        scores.sort { $0.score > $1.score }
        guard let best = scores.first, best.score.isFinite else { return nil }
        let second = scores[1].score
        let confidence = max(0, min(1, (best.score - second) / max(abs(best.score), 1e-9)))
        return KeyResult(key: best.key, confidence: confidence, tuningCents: tuningCents)
    }

    /// Correlação de Pearson entre dois vetores de 12 posições.
    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let meanA = a.reduce(0, +) / Double(a.count)
        let meanB = b.reduce(0, +) / Double(b.count)
        var numerator = 0.0, squaresA = 0.0, squaresB = 0.0
        for i in 0..<a.count {
            let da = a[i] - meanA, db = b[i] - meanB
            numerator += da * db
            squaresA += da * da
            squaresB += db * db
        }
        let denominator = (squaresA * squaresB).squareRoot()
        return denominator > 0 ? numerator / denominator : -1
    }
}
