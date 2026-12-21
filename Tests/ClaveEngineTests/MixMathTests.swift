import ClaveEngine
import Foundation
import Testing

private func key(_ code: String) -> MusicalKey { MusicalKey(code: code)! }

@Test func rateHandlesHalfAndDoubleTempo() {
    #expect(MixMath.rate(trackBPM: 124, masterBPM: 124) == 1)
    #expect(MixMath.rate(trackBPM: 62, masterBPM: 124) == 1)
    #expect(MixMath.rate(trackBPM: 140, masterBPM: 70) == 1)
    #expect(abs(MixMath.rate(trackBPM: 120, masterBPM: 126) - 1.05) < 1e-9)
    #expect(abs(MixMath.rate(trackBPM: 87, masterBPM: 180) - 180.0 / 174) < 1e-9)
    #expect(MixMath.rate(trackBPM: 0, masterBPM: 124) == 1)
    #expect(MixMath.rate(trackBPM: -5, masterBPM: 124) == 1)
    #expect(MixMath.rate(trackBPM: 124, masterBPM: Double.nan) == 1)
    #expect(MixMath.rate(trackBPM: Double.infinity, masterBPM: 124) == 1)
}

@Test func keyMatchFromTheSpecExample() {
    // "5A → 12A, +1 semitom"
    #expect(MixMath.keyMatch(key("5A"), to: key("12A")) == KeyMatch(semitones: 1, result: key("12A"), relation: .same))
}

@Test func compatibleKeysNeedNoShift() {
    let anchor = key("8A")
    let expected: [(String, KeyRelation)] = [("8A", .same), ("8B", .relative), ("7A", .neighbor), ("9A", .neighbor)]
    for (code, relation) in expected {
        #expect(MixMath.keyMatch(key(code), to: anchor) == KeyMatch(semitones: 0, result: key(code), relation: relation))
        #expect(MixMath.relation(key(code), to: anchor) == relation)
    }
    #expect(MixMath.relation(key("3A"), to: anchor) == nil)
    #expect(MixMath.relation(key("9B"), to: anchor) == nil)
}

@Test func tiesGoToTheBetterRelationAndThenUp() {
    // Ré# menor fica entre Ré menor (7A) e Mi menor (9A), os dois vizinhos de 8A: vale o que sobe.
    #expect(MixMath.keyMatch(key("2A"), to: key("8A")) == KeyMatch(semitones: 1, result: key("9A"), relation: .neighbor))
    #expect(MixMath.transposed(key("8A"), by: 12) == key("8A"))
    #expect(MixMath.transposed(key("8A"), by: -2) == MusicalKey(tonic: 7, isMinor: true))
}

@Test func everyPairOfKeysFindsAMatchWithinSixSemitones() {
    for candidate in MusicalKey.all {
        for anchor in MusicalKey.all {
            let match = MixMath.keyMatch(candidate, to: anchor)
            #expect(abs(match.semitones) <= 6)
            #expect(match.result == MixMath.transposed(candidate, by: match.semitones))
            #expect(MixMath.relation(match.result, to: anchor) == match.relation)
            for smaller in -6...6 where abs(smaller) < abs(match.semitones) {
                #expect(MixMath.relation(MixMath.transposed(candidate, by: smaller), to: anchor) == nil)
            }
        }
    }
}

@Test func alignedTimeKeepsBeatsTogether() {
    let a = TempoResult(bpm: 120, firstBeat: 0.5, confidence: 1)
    let b = TempoResult(bpm: 128, firstBeat: 0.2, confidence: 1)
    let rateA = MixMath.rate(trackBPM: 120, masterBPM: 124), rateB = MixMath.rate(trackBPM: 128, masterBPM: 124)
    // Batida 8 de A ↔ batida 8 de B.
    #expect(abs(MixMath.alignedTime(timeA: a.beat(8), tempoA: a, rateA: rateA, tempoB: b, rateB: rateB) - b.beat(8)) < 1e-9)
    // No meio de uma batida, a mesma fração.
    let middle = MixMath.alignedTime(timeA: a.beat(3) + 0.25 * a.beatInterval, tempoA: a, rateA: rateA, tempoB: b, rateB: rateB)
    #expect(abs(middle - (b.beat(3) + 0.25 * b.beatInterval)) < 1e-9)
    // Metade do andamento: a faixa lenta anda uma batida dela para cada duas da âncora.
    let slow = TempoResult(bpm: 62, firstBeat: 1, confidence: 1)
    let rateSlow = MixMath.rate(trackBPM: 62, masterBPM: 124)
    let viaHalf = MixMath.alignedTime(timeA: a.beat(8), tempoA: a, rateA: rateA, tempoB: slow, rateB: rateSlow)
    #expect(abs(viaHalf - slow.beat(4)) < 1e-9)
}

@Test func phaseLockedStaysOnTheGridNearTheTarget() {
    let a = TempoResult(bpm: 120, firstBeat: 0.5, confidence: 1)
    let b = TempoResult(bpm: 128, firstBeat: 0.2, confidence: 1)
    let rateA = 124.0 / 120, rateB = 124.0 / 128
    let timeA = a.beat(5) + 0.3 * a.beatInterval
    for target in [0.0, 10.0, 33.33, 100.7] {
        let locked = MixMath.phaseLocked(near: target, timeA: timeA, tempoA: a, rateA: rateA, tempoB: b, rateB: rateB)
        // Fica a no máximo meia batida do alvo…
        #expect(abs(locked - target) <= b.beatInterval / 2 + 1e-9)
        // …e na mesma fração de batida de A.
        let fraction = ((locked - b.firstBeat) / b.beatInterval - 0.3).truncatingRemainder(dividingBy: 1)
        #expect(min(abs(fraction), 1 - abs(fraction)) < 1e-6)
    }
}

@Test func wrappedBringsThePointInsideTheTrack() {
    // 120 BPM tocando na taxa 1: 32 batidas = 16 s; a margem do fim são 4 batidas = 2 s.
    #expect(abs(MixMath.wrapped(75, rate: 1, masterBeat: 0.5, duration: 60) - 43) < 1e-9)
    #expect(abs(MixMath.wrapped(-3, rate: 1, masterBeat: 0.5, duration: 60) - 13) < 1e-9)
    #expect(MixMath.wrapped(20, rate: 1, masterBeat: 0.5, duration: 60) == 20)
    // Faixa curta demais para andar de 32 em 32: o ponto mais perto do começo que mantém a fase.
    #expect(abs(MixMath.wrapped(75.2, rate: 1, masterBeat: 0.5, duration: 5) - 0.2) < 1e-9)
    // Com a faixa acelerada, o passo é medido no tempo da faixa.
    #expect(abs(MixMath.wrapped(100, rate: 1.25, masterBeat: 0.5, duration: 90) - 80) < 1e-9)
    #expect(MixMath.wrapped(Double.nan, rate: 1, masterBeat: 0.5, duration: 60) == 0)
}

@Test func loopStartsOnTheBeatAndLastsWholeBeats() throws {
    let tempo = TempoResult(bpm: 120, firstBeat: 0.5, confidence: 1)
    let loop = try #require(MixMath.loopRange(at: 3.3, beats: 4, tempo: tempo, duration: 60))
    #expect(abs(loop.lowerBound - 3.0) < 1e-9)
    #expect(abs(loop.upperBound - 5.0) < 1e-9)
    let exact = try #require(MixMath.loopRange(at: 3.0, beats: 1, tempo: tempo, duration: 60))
    #expect(abs(exact.lowerBound - 3.0) < 1e-9 && abs(exact.upperBound - 3.5) < 1e-9)
    // Antes da primeira batida: começa na primeira batida que cabe na faixa.
    let early = try #require(MixMath.loopRange(at: 0.2, beats: 2, tempo: tempo, duration: 60))
    #expect(abs(early.lowerBound - 0.0) < 1e-9 && abs(early.upperBound - 1.0) < 1e-9)
}

@Test func loopWithoutGridOrPastTheEndIsNil() {
    let tempo = TempoResult(bpm: 120, firstBeat: 0.5, confidence: 1)
    #expect(MixMath.loopRange(at: 3, beats: 4, tempo: nil, duration: 60) == nil)
    #expect(MixMath.loopRange(at: 59, beats: 4, tempo: tempo, duration: 60) == nil)
    #expect(MixMath.loopRange(at: 3, beats: 0, tempo: tempo, duration: 60) == nil)
    #expect(MixMath.loopRange(at: Double.nan, beats: 4, tempo: tempo, duration: 60) == nil)
}

@Test func crossfaderCurve() {
    #expect(MixMath.crossfade(0) == (1, 0))
    #expect(MixMath.crossfade(0.5) == (1, 1))
    #expect(MixMath.crossfade(1) == (0, 1))
    #expect(MixMath.crossfade(0.25) == (1, 0.5))
    #expect(MixMath.crossfade(0.75) == (0.5, 1))
    #expect(MixMath.crossfade(-3) == (1, 0))
    #expect(MixMath.crossfade(7) == (0, 1))
    #expect(MixMath.crossfade(Double.nan) == (1, 1))
}

@Test func decibelTexts() {
    #expect(MixMath.decibelText(1) == "0,0 dB")
    #expect(MixMath.decibelText(0.5) == "−6,0 dB")
    #expect(MixMath.decibelText(0) == "−∞ dB")
    #expect(MixMath.decibelText(2) == "+6,0 dB")
    #expect(MixMath.decibelText(Double.nan) == "−∞ dB")
}

@Test func mixGainsLeaveRoomWhenBothDecksSound() {
    func gains(_ fader: Double, _ a: Double = 1, _ b: Double = 1, loadedA: Bool = true, loadedB: Bool = true) -> (a: Double, b: Double) {
        MixMath.mixGains(crossfader: fader, volumeA: a, volumeB: b, loadedA: loadedA, loadedB: loadedB)
    }
    // Duas faixas no volume máximo somadas passam do limite da saída de som e distorcem. Por isso, com os dois
    // decks carregados e o crossfader no meio, cada um sai pela metade: a soma nunca passa de 1.
    #expect(gains(0.5) == (0.5, 0.5))
    #expect(gains(0) == (1, 0))
    #expect(gains(1) == (0, 1))
    let quarter = gains(0.25)
    #expect(abs(quarter.a - 2.0 / 3) < 1e-9 && abs(quarter.b - 1.0 / 3) < 1e-9)
    // Um deck só carregado toca inteiro, onde quer que o crossfader esteja do lado dele.
    #expect(gains(0.5, loadedB: false).a == 1)
    #expect(gains(0.5, loadedA: false).b == 1)
    // Faders que já somam menos de 1 ficam como estão.
    #expect(gains(0.5, 0.5, 0.4) == (0.5, 0.4))
    #expect(gains(0.5, 0, 1) == (0, 1))
    // Em qualquer posição a soma fica em 1 ou menos.
    for step in 0...20 {
        let mixed = gains(Double(step) / 20)
        #expect(mixed.a + mixed.b <= 1 + 1e-9)
        #expect(mixed.a >= 0 && mixed.b >= 0)
    }
    #expect(gains(Double.nan) == (0.5, 0.5))
}
