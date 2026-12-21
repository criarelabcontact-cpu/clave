import ClaveEngine
import Foundation

/// Para que os dois decks estão sendo usados.
public enum MixMode: String, Sendable, CaseIterable {
    /// Ouvir duas faixas uma por cima da outra.
    case mashup
    /// Ouvir a passagem do fim de uma faixa para o começo da outra.
    case djMix
}

/// O que o dono pediu para restringir nas ideias.
public struct IdeaFilter: Equatable, Sendable {
    /// Só faixas desta playlist. Quem chama `MixIdeas.ideas` é que passa só as faixas dela.
    public var playlistID: Int64?
    public var bpmRange: ClosedRange<Double>?
    public var energyRange: ClosedRange<Int>?

    public init() {}

    public var isActive: Bool { playlistID != nil || bpmRange != nil || energyRange != nil }
}

/// Uma faixa sugerida para tocar com a âncora.
public struct MixIdea: Equatable, Sendable, Identifiable {
    public var track: Track
    /// Semitons que a faixa sobe ou desce para combinar com a âncora (0 = toca como é).
    public var semitones: Int
    /// O tom em que ela fica.
    public var resultKey: MusicalKey
    public var relation: KeyRelation
    /// Quanto ela acelera ou freia para acompanhar o BPM da sessão.
    public var rate: Double

    public var id: Int64 { track.id }
}

/// Escolhe, na coleção, as faixas que combinam com a faixa do deck A.
public enum MixIdeas {
    /// Mashup: até quantos semitons uma faixa pode ser transposta.
    public static let maxSemitones = 2
    /// Mashup: até quanto o andamento pode mudar (12 %).
    public static let mashupStretch = 0.12
    /// DJ mix: até quanto o andamento pode mudar (8 %, o curso de um pitch de toca-discos).
    public static let djMixStretch = 0.08
    /// DJ mix: até quanto a energia pode ficar acima ou abaixo da âncora.
    public static let djMixEnergySpan = 2

    public static func ideas(
        for anchor: Track, anchorShift: Int = 0, masterBPM: Double? = nil, among candidates: [Track],
        mode: MixMode, filter: IdeaFilter = IdeaFilter()
    ) -> [MixIdea] {
        guard let anchorKey = anchor.key, let anchorBPM = anchor.bpm, anchorBPM.isFinite, anchorBPM > 0 else { return [] }
        let targetKey = MixMath.transposed(anchorKey, by: anchorShift)
        let master = masterBPM.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? anchorBPM

        struct Ranked {
            var idea: MixIdea
            var tempoSteps: Int
            var energyGap: Int
        }
        var ranked: [Ranked] = []
        for track in candidates {
            guard track.id != anchor.id, track.state == .ready,
                  let key = track.key, let bpm = track.bpm, bpm.isFinite, bpm > 0 else { continue }
            if let range = filter.bpmRange, !range.contains(bpm) { continue }
            if let range = filter.energyRange {
                guard let energy = track.energy, range.contains(energy) else { continue }
            }
            let rate = MixMath.rate(trackBPM: bpm, masterBPM: master)
            let stretch = abs(rate - 1)
            // Sem energia num dos lados, a faixa entra, mas depois das que têm a energia conhecida.
            let energyGap = anchor.energy.flatMap { own in track.energy.map { abs($0 - own) } }

            let match: KeyMatch
            switch mode {
            case .mashup:
                match = MixMath.keyMatch(key, to: targetKey)
                guard abs(match.semitones) <= maxSemitones, stretch <= mashupStretch else { continue }
            case .djMix:
                guard let relation = MixMath.relation(key, to: targetKey), stretch <= djMixStretch else { continue }
                if let energyGap, energyGap > djMixEnergySpan { continue }
                match = KeyMatch(semitones: 0, result: key, relation: relation)
            }
            ranked.append(Ranked(
                idea: MixIdea(track: track, semitones: match.semitones, resultKey: match.result, relation: match.relation, rate: rate),
                tempoSteps: Int((stretch / 0.005).rounded()),
                energyGap: energyGap ?? 99))
        }

        func order(_ item: Ranked) -> [Int] {
            switch mode {
            case .mashup: return [abs(item.idea.semitones), item.idea.relation.rawValue, item.tempoSteps, item.energyGap]
            case .djMix: return [item.idea.relation.rawValue, item.energyGap, item.tempoSteps]
            }
        }
        return ranked.sorted { first, second in
            let a = order(first), b = order(second)
            if a != b { return a.lexicographicallyPrecedes(b) }
            let titles = first.idea.track.title.localizedCaseInsensitiveCompare(second.idea.track.title)
            if titles != .orderedSame { return titles == .orderedAscending }
            return first.idea.id < second.idea.id
        }.map(\.idea)
    }

    /// De onde cada faixa começa ao testar uma passagem: o fim da faixa A com o começo da faixa B.
    public static func mixPoints(
        cuesA: [CuePoint], tempoA: TempoResult?, durationA: Double, cuesB: [CuePoint], tempoB: TempoResult?
    ) -> (a: Double, b: Double) {
        let gridA = tempoA.flatMap { $0.beatInterval.isFinite && $0.beatInterval > 0 ? $0 : nil }
        // O que precisa sobrar depois do ponto de saída: 16 batidas, ou 8 segundos sem grade.
        let room = gridA.map { 16 * $0.beatInterval } ?? 8
        let a: Double
        if let cue = cuesA.map(\.time).sorted().last(where: { $0 >= 0 && $0 <= durationA - room }) {
            a = cue
        } else if let gridA {
            a = max(0, gridA.nearestBeat(to: max(0, durationA - 32 * gridA.beatInterval)))
        } else {
            a = max(0, durationA - 30)
        }
        let b = cuesB.map(\.time).min() ?? tempoB.map { max(0, $0.firstBeat) } ?? 0
        return (a, b)
    }
}
