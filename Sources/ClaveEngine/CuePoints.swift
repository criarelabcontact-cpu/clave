import Accelerate
import Foundation

/// Um ponto marcado na música para pular direto até ele.
public struct CuePoint: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var time: Double
    public var name: String
    /// `true` quando foi o app que colocou; `false` quando foi o dono.
    public var isAutomatic: Bool

    public init(id: UUID = UUID(), time: Double, name: String, isAutomatic: Bool = false) {
        self.id = id
        self.time = time
        self.name = name
        self.isAutomatic = isAutomatic
    }
}

/// Acha os momentos em que a música muda de trecho (entrada do bumbo, pausa, volta).
public enum CueDetector {
    public static let maxCues = 8
    public static let minSpacingSeconds = 8.0

    static let silenceRms: Float = 1e-4
    /// Quantos blocos (batidas, ou meios segundos sem grade) são comparados de cada lado.
    static let contextBlocks = 8
    static let blockSecondsWithoutTempo = 0.5
    /// Uma mudança só vira cue se passar destes dois pisos.
    static var relativeNoveltyFloor = 0.25
    static var absoluteNoveltyFloorDb = 2.0
    /// Faixa útil de cada medida, em dB abaixo do ponto mais forte da música.
    static let dynamicRangeDb = 60.0
    /// Nenhum cue automático nos últimos segundos da música.
    static let tailSeconds = 8.0
    /// Tamanho da frase usada para os marcos, quando sobram cues.
    static let phraseBeats = 32

    public static func detect(samples: [Float], sampleRate: Double, tempo: TempoResult?) -> [CuePoint] {
        guard !samples.isEmpty else { return [] }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        guard rms > silenceRms else { return [] }

        let duration = Double(samples.count) / sampleRate
        let soundStart = TempoDetector.startOfSound(samples: samples, sampleRate: sampleRate)
        var first = tempo?.firstBeat ?? soundStart
        if first < 0 || first >= duration { first = soundStart }

        var chosen: [Double] = [first]
        guard duration >= 2 * minSpacingSeconds else { return cues(at: chosen) }

        // Com grade, dois cues podem ficar a uma frase curta (16 batidas) um do outro.
        let spacing = tempo.map { min(minSpacingSeconds, 15.5 * $0.beatInterval) } ?? minSpacingSeconds
        let lastAllowed = duration - tailSeconds

        // 1. Mudanças de trecho de verdade, das maiores para as menores.
        //    O começo e o fim da música ficam de fora antes de medir o piso: o corte para o silêncio
        //    no fim é sempre a maior "mudança" e esconderia todas as outras.
        let changes = sectionChangesUnfiltered(samples: samples, sampleRate: sampleRate, tempo: tempo, duration: duration)
            .filter { $0.time >= first + spacing && $0.time <= lastAllowed }
        let floor = max(absoluteNoveltyFloorDb, relativeNoveltyFloor * (changes.map(\.novelty).max() ?? 0))
        for change in changes.sorted(by: { $0.novelty > $1.novelty }) where change.novelty >= floor {
            if chosen.count == maxCues { break }
            if chosen.allSatisfy({ abs($0 - change.time) >= spacing }) { chosen.append(change.time) }
        }

        // 2. Se sobrar lugar, marcos de frase: a cada 32 batidas, sempre o ponto mais longe dos cues que já existem.
        if let tempo, chosen.count < maxCues {
            let phrase = Double(phraseBeats) * tempo.beatInterval
            var marks: [Double] = []
            var mark = first + phrase
            while mark <= lastAllowed {
                marks.append(mark)
                mark += phrase
            }
            while chosen.count < maxCues {
                let best = marks.max { a, b in
                    distance(from: a, to: chosen) < distance(from: b, to: chosen)
                }
                guard let best, distance(from: best, to: chosen) >= phrase * 0.99 else { break }
                chosen.append(best)
            }
        }
        return cues(at: chosen)
    }

    private static func distance(from time: Double, to chosen: [Double]) -> Double {
        chosen.map { abs($0 - time) }.min() ?? .infinity
    }

    private static func cues(at times: [Double]) -> [CuePoint] {
        times.sorted().enumerated().map { index, time in
            CuePoint(time: time, name: "Cue \(index + 1)", isAutomatic: true)
        }
    }

    /// Fronteiras onde o som de depois é diferente do som de antes, com o tamanho da diferença em dB.
    /// Devolve todos os picos, sem aplicar os pisos.
    static func sectionChangesUnfiltered(samples: [Float], sampleRate: Double, tempo: TempoResult?, duration: Double) -> [(time: Double, novelty: Double)] {
        let frames = BandFrames(samples: samples, sampleRate: sampleRate)
        let block = tempo?.beatInterval ?? blockSecondsWithoutTempo
        // Os blocos começam numa batida, então toda fronteira cai em cima da grade.
        let origin = tempo.map { $0.firstBeat - ($0.firstBeat / block).rounded(.down) * block } ?? 0
        let blockCount = Int((duration - origin) / block)
        guard blockCount >= 4 else { return [] }

        // Quatro medidas por bloco, em dB: graves, médios, agudos e total.
        var features = [[Double]](repeating: [Double](repeating: 0, count: 4), count: blockCount)
        for index in 0..<blockCount {
            let start = origin + Double(index) * block
            let range = frames.frameRange(from: start, to: start + block)
            guard !range.isEmpty else { continue }
            var low = 0.0, mid = 0.0, high = 0.0
            for frame in range {
                low += Double(frames.low[frame])
                mid += Double(frames.mid[frame])
                high += Double(frames.high[frame])
            }
            let count = Double(range.count)
            features[index] = [low / count, mid / count, high / count, (low + mid + high) / count]
        }
        let strongest = features.map { $0[3] }.max() ?? 0
        guard strongest > 0 else { return [] }
        let floorPower = strongest * pow(10, -dynamicRangeDb / 10)
        for index in 0..<blockCount {
            features[index] = features[index].map { 10 * log10(max($0, floorPower)) }
        }

        // Novidade em cada fronteira: média dos blocos de depois menos a média dos blocos de antes.
        var novelty = [Double](repeating: 0, count: blockCount + 1)
        for boundary in 2...(blockCount - 2) {
            let before = max(0, boundary - contextBlocks)..<boundary
            let after = boundary..<min(blockCount, boundary + contextBlocks)
            var total = 0.0
            for feature in 0..<4 {
                let meanBefore = before.reduce(0.0) { $0 + features[$1][feature] } / Double(before.count)
                let meanAfter = after.reduce(0.0) { $0 + features[$1][feature] } / Double(after.count)
                total += abs(meanAfter - meanBefore)
            }
            novelty[boundary] = total / 4
        }

        var changes: [(time: Double, novelty: Double)] = []
        for boundary in 2...(blockCount - 2) {
            let value = novelty[boundary]
            if value > novelty[boundary - 1], value >= novelty[boundary + 1] {
                changes.append((origin + Double(boundary) * block, value))
            }
        }
        return changes
    }
}
