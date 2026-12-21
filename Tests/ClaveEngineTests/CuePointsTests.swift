import Foundation
import Testing
@testable import ClaveEngine

/// 32 s de bumbo, 16 s de nota sustentada, 32 s de bumbo, a 120 BPM.
private func breakdownTrack(sampleRate sr: Double = 22_050) -> [Float] {
    Synth.clickTrack(bpm: 120, seconds: 32, sampleRate: sr)
        + Synth.sine(freq: 220, seconds: 16, sampleRate: sr, amplitude: 0.2)
        + Synth.clickTrack(bpm: 120, seconds: 32, sampleRate: sr)
}

@Test func findsTheBreakdownAndStaysOnTheGrid() throws {
    let sr = 22_050.0
    let s = breakdownTrack()
    let tempo = try #require(TempoDetector.detect(samples: s, sampleRate: sr))
    let cues = CueDetector.detect(samples: s, sampleRate: sr, tempo: tempo)
    #expect((2...8).contains(cues.count))
    #expect(cues.map(\.time) == cues.map(\.time).sorted())
    #expect(cues.first!.time < 1.0)
    #expect(cues.contains { abs($0.time - 32) < 1.0 })
    #expect(cues.contains { abs($0.time - 48) < 1.0 })
    #expect(zip(cues, cues.dropFirst()).allSatisfy { $1.time - $0.time >= 8 })
    #expect(cues.map(\.name) == (1...cues.count).map { "Cue \($0)" })
    #expect(cues.allSatisfy { $0.isAutomatic })
    // Com grade, todo cue cai em cima de uma batida.
    #expect(cues.allSatisfy { abs(tempo.nearestBeat(to: $0.time) - $0.time) < 0.001 })
}

@Test func findsSectionChangesWithoutATempo() {
    let cues = CueDetector.detect(samples: breakdownTrack(), sampleRate: 22_050, tempo: nil)
    #expect(cues.contains { abs($0.time - 32) < 1.5 })
    #expect(cues.contains { abs($0.time - 48) < 1.5 })
}

@Test func neverReturnsMoreThanEightCues() throws {
    // 12 trechos de 16 s alternando bumbo e nota sustentada: 11 mudanças.
    let sr = 22_050.0
    var s: [Float] = []
    for section in 0..<12 {
        s += section % 2 == 0
            ? Synth.clickTrack(bpm: 120, seconds: 16, sampleRate: sr)
            : Synth.sine(freq: 220, seconds: 16, sampleRate: sr, amplitude: 0.2)
    }
    let tempo = TempoDetector.detect(samples: s, sampleRate: sr)
    let cues = CueDetector.detect(samples: s, sampleRate: sr, tempo: tempo)
    #expect(cues.count == CueDetector.maxCues)
    #expect(zip(cues, cues.dropFirst()).allSatisfy { $1.time - $0.time >= CueDetector.minSpacingSeconds })
    #expect(Set(cues.map(\.id)).count == cues.count)
}

@Test func steadyTrackGetsEvenlySpacedPhraseCues() throws {
    // Sem nenhuma mudança de trecho, os cues viram marcos a cada 32 batidas, para pular pela música.
    let s = Synth.clickTrack(bpm: 120, seconds: 60, sampleRate: 22_050)
    let tempo = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    let cues = CueDetector.detect(samples: s, sampleRate: 22_050, tempo: tempo)
    #expect(cues.map { ($0.time * 10).rounded() / 10 } == [0, 16, 32, 48])
}

@Test func steadyTrackWithoutTempoGetsOnlyTheStartingCue() {
    // Sem grade de batidas não há como marcar frases: fica só o começo.
    let s = Synth.sine(freq: 220, seconds: 60, sampleRate: 22_050, amplitude: 0.3)
    let cues = CueDetector.detect(samples: s, sampleRate: 22_050, tempo: nil)
    #expect(cues.count == 1)
    #expect(cues[0].time < 0.1)
}

@Test func theEndOfTheTrackDoesNotHideEarlierChanges() throws {
    // Uma mudança moderada no meio e o corte brusco para o silêncio no fim: o cue do meio tem de aparecer.
    let sr = 22_050.0
    let loud = Synth.clickTrack(bpm: 120, seconds: 32, sampleRate: sr)
    let softer = Synth.clickTrack(bpm: 120, seconds: 32, sampleRate: sr).map { $0 * 0.45 }
    let s = loud + softer + Synth.silence(seconds: 6, sampleRate: sr)
    let tempo = try #require(TempoDetector.detect(samples: s, sampleRate: sr))
    let cues = CueDetector.detect(samples: s, sampleRate: sr, tempo: tempo)
    #expect(cues.contains { abs($0.time - 32) < 1.0 })
    #expect(cues.allSatisfy { $0.time <= 70 - CueDetector.tailSeconds })
}

@Test func noCuesForSilenceOrTinyClips() {
    #expect(CueDetector.detect(samples: Synth.silence(seconds: 30, sampleRate: 22_050), sampleRate: 22_050, tempo: nil).isEmpty)
    #expect(CueDetector.detect(samples: Synth.clickTrack(bpm: 120, seconds: 3, sampleRate: 22_050), sampleRate: 22_050, tempo: nil).count <= 1)
}
