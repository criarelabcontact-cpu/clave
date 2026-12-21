import Foundation

/// Como o tom de uma faixa se encaixa no de outra, na roda de tons.
public enum KeyRelation: Int, Comparable, Sendable {
    /// A mesma casa e a mesma letra.
    case same = 0
    /// A mesma casa, a outra letra (o relativo maior ou menor).
    case relative = 1
    /// Uma casa vizinha, com a mesma letra.
    case neighbor = 2

    public static func < (lhs: KeyRelation, rhs: KeyRelation) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A transposição que deixa uma faixa compatível com outra.
public struct KeyMatch: Equatable, Sendable {
    /// Semitons a subir (+) ou descer (−). Zero quando os tons já combinam.
    public var semitones: Int
    /// O tom em que a faixa fica depois da transposição.
    public var result: MusicalKey
    public var relation: KeyRelation

    public init(semitones: Int, result: MusicalKey, relation: KeyRelation) {
        self.semitones = semitones
        self.result = result
        self.relation = relation
    }
}

/// As contas de tocar duas faixas juntas: andamento, tom, batidas, loop e volumes.
public enum MixMath {
    /// Quanto a faixa precisa acelerar (acima de 1) ou frear (abaixo de 1) para acompanhar o BPM mestre.
    /// Vale também a metade e o dobro: uma faixa de 62 BPM acompanha 124 sem mudar nada.
    public static func rate(trackBPM: Double, masterBPM: Double) -> Double {
        guard trackBPM.isFinite, masterBPM.isFinite, trackBPM > 0, masterBPM > 0 else { return 1 }
        let direct = masterBPM / trackBPM
        return [direct, direct / 2, direct * 2].min { abs(log($0)) < abs(log($1)) } ?? 1
    }

    /// Como `key` se encaixa em `anchor`; `nil` se os dois não combinam.
    public static func relation(_ key: MusicalKey, to anchor: MusicalKey) -> KeyRelation? {
        if key == anchor { return .same }
        if key.number == anchor.number { return .relative }
        if key.isMinor == anchor.isMinor {
            let distance = abs(key.number - anchor.number)
            if distance == 1 || distance == 11 { return .neighbor }
        }
        return nil
    }

    public static func transposed(_ key: MusicalKey, by semitones: Int) -> MusicalKey {
        MusicalKey(tonic: key.tonic + semitones, isMinor: key.isMinor)
    }

    /// A menor transposição (de −6 a +6 semitons) que deixa `key` compatível com `anchor`.
    /// No empate, vale a relação mais próxima; depois, a que sobe.
    public static func keyMatch(_ key: MusicalKey, to anchor: MusicalKey) -> KeyMatch {
        var best: KeyMatch?
        for distance in 0...6 {
            for semitones in distance == 0 ? [0] : [distance, -distance] {
                let result = transposed(key, by: semitones)
                guard let relation = relation(result, to: anchor) else { continue }
                if best.map({ relation < $0.relation }) ?? true {
                    best = KeyMatch(semitones: semitones, result: result, relation: relation)
                }
            }
            if let best { return best }
        }
        // Não acontece: seis semitons para cada lado alcançam qualquer tom do mesmo modo.
        return KeyMatch(semitones: 0, result: key, relation: .neighbor)
    }

    /// O ponto da faixa B que soa junto com `timeA` da faixa A: o mesmo tempo de som desde a primeira batida de cada uma.
    public static func alignedTime(
        timeA: Double, tempoA: TempoResult, rateA: Double, tempoB: TempoResult, rateB: Double
    ) -> Double {
        tempoB.firstBeat + (timeA - tempoA.firstBeat) / safe(rateA) * safe(rateB)
    }

    /// O ponto da faixa B mais próximo de `time` em que as batidas continuam caindo junto com as de A.
    public static func phaseLocked(
        near time: Double, timeA: Double, tempoA: TempoResult, rateA: Double, tempoB: TempoResult, rateB: Double
    ) -> Double {
        // Uma batida mestre, medida no tempo da faixa B.
        let step = tempoA.beatInterval / safe(rateA) * safe(rateB)
        guard time.isFinite, step.isFinite, step > 0 else { return time.isFinite ? time : 0 }
        let aligned = alignedTime(timeA: timeA, tempoA: tempoA, rateA: rateA, tempoB: tempoB, rateB: rateB)
        return aligned + ((time - aligned) / step).rounded() * step
    }

    /// Traz `time` para dentro da faixa andando de 32 em 32 batidas mestres, para não sair da frase.
    /// Se a faixa for curta demais para isso, devolve o ponto mais perto do começo que mantém a batida.
    public static func wrapped(_ time: Double, rate: Double, masterBeat: Double, duration: Double) -> Double {
        let beat = masterBeat * safe(rate)
        guard time.isFinite, beat.isFinite, beat > 0, duration.isFinite else { return 0 }
        let phrase = 32 * beat
        let limit = duration - 4 * beat
        if time >= 0, time <= limit { return time }
        if limit >= phrase {
            var moved = time
            if moved < 0 { moved += ceil(-moved / phrase) * phrase }
            if moved > limit { moved -= ceil((moved - limit) / phrase) * phrase }
            if moved >= 0 { return moved }
        }
        let remainder = time.truncatingRemainder(dividingBy: beat)
        return remainder < 0 ? remainder + beat : remainder
    }

    /// O trecho de um loop: começa na batida em que `time` está e dura `beats` batidas.
    /// `nil` sem grade de batidas ou quando o trecho passaria do fim da faixa.
    public static func loopRange(at time: Double, beats: Double, tempo: TempoResult?, duration: Double) -> ClosedRange<Double>? {
        guard let tempo, time.isFinite, beats.isFinite, beats > 0, tempo.beatInterval.isFinite, tempo.beatInterval > 0 else {
            return nil
        }
        var start = tempo.firstBeat + floor((time - tempo.firstBeat) / tempo.beatInterval + 1e-9) * tempo.beatInterval
        while start < -1e-9 { start += tempo.beatInterval }
        start = max(0, start)
        let end = start + beats * tempo.beatInterval
        guard end <= duration + 1e-9 else { return nil }
        return start...end
    }

    /// A curva do crossfader: 0 = só o deck A, 1 = só o deck B, no meio os dois com o mesmo peso.
    /// O volume final de cada deck sai de `mixGains`, que deixa folga para a soma dos dois.
    public static func crossfade(_ position: Double) -> (a: Double, b: Double) {
        guard position.isFinite else { return (1, 1) }
        let x = max(0, min(1, position))
        return (min(1, 2 * (1 - x)), min(1, 2 * x))
    }

    /// O volume com que cada deck sai, juntando o fader de cada um e o crossfader.
    ///
    /// Duas faixas no volume máximo somadas passam do limite da saída de som, que corta o excesso e distorce.
    /// Por isso, quando os dois decks têm faixa, os dois volumes são reduzidos na mesma proporção até a soma
    /// caber em 1: no meio do crossfader cada um sai pela metade; nas pontas, um deck sai inteiro.
    public static func mixGains(
        crossfader: Double, volumeA: Double, volumeB: Double, loadedA: Bool, loadedB: Bool
    ) -> (a: Double, b: Double) {
        func clean(_ volume: Double) -> Double { volume.isFinite ? max(0, min(1, volume)) : 0 }
        let fade = crossfade(crossfader)
        let a = clean(volumeA) * fade.a, b = clean(volumeB) * fade.b
        let sum = (loadedA ? a : 0) + (loadedB ? b : 0)
        let room = sum > 1 ? 1 / sum : 1
        return (a * room, b * room)
    }

    /// O volume escrito em decibéis: "0,0 dB", "−6,0 dB", "−∞ dB".
    public static func decibelText(_ gain: Double) -> String {
        guard gain.isFinite, gain > 0 else { return "−∞ dB" }
        let decibels = 20 * log10(gain)
        let rounded = (decibels * 10).rounded() / 10
        let digits = String(format: "%.1f", abs(rounded)).replacingOccurrences(of: ".", with: ",")
        if rounded == 0 { return "\(digits) dB" }
        return (rounded < 0 ? "−" : "+") + digits + " dB"
    }

    private static func safe(_ rate: Double) -> Double {
        rate.isFinite && rate > 0 ? rate : 1
    }
}
