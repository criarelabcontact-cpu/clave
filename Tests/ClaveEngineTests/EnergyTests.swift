import Foundation
import Testing
@testable import ClaveEngine

@Test func louderAndDenserIsMoreEnergetic() throws {
    let club = Synth.clickTrack(bpm: 126, seconds: 20, sampleRate: 22_050)
    let pad = Synth.sine(freq: 220, seconds: 20, sampleRate: 22_050, amplitude: 0.1)
    let a = try #require(EnergyMeter.level(samples: club, sampleRate: 22_050, bpm: 126))
    let b = try #require(EnergyMeter.level(samples: pad, sampleRate: 22_050, bpm: nil))
    #expect((1...10).contains(a) && (1...10).contains(b))
    #expect(a >= b + 3)
    #expect((6...8).contains(a))
}

@Test func silenceHasNoEnergyLevel() {
    #expect(EnergyMeter.level(samples: Synth.silence(seconds: 20, sampleRate: 22_050), sampleRate: 22_050, bpm: nil) == nil)
    #expect(EnergyMeter.level(samples: [], sampleRate: 22_050, bpm: nil) == nil)
}

@Test func oneLevelPerSegment() {
    let s = Synth.sine(freq: 220, seconds: 10, sampleRate: 22_050, amplitude: 0.1)
        + Synth.clickTrack(bpm: 126, seconds: 10, sampleRate: 22_050)
    let l = EnergyMeter.levels(samples: s, sampleRate: 22_050, bpm: 126, boundaries: [0, 10, 20])
    #expect(l.count == 2 && l[1] > l[0])
}

@Test func mutedSegmentGetsTheLowestLevel() {
    let s = Synth.clickTrack(bpm: 126, seconds: 10, sampleRate: 22_050)
        + Synth.silence(seconds: 10, sampleRate: 22_050)
    let l = EnergyMeter.levels(samples: s, sampleRate: 22_050, bpm: 126, boundaries: [0, 10, 20])
    #expect(l.count == 2)
    #expect(l[1] == 1)
    #expect(l[0] >= 5)
}

@Test func segmentLevelsIgnoreBoundariesOutsideTheAudio() {
    let s = Synth.clickTrack(bpm: 126, seconds: 10, sampleRate: 22_050)
    #expect(EnergyMeter.levels(samples: s, sampleRate: 22_050, bpm: 126, boundaries: []).isEmpty)
    #expect(EnergyMeter.levels(samples: s, sampleRate: 22_050, bpm: 126, boundaries: [0]).isEmpty)
    // Um limite além do fim do áudio é tratado como o fim.
    #expect(EnergyMeter.levels(samples: s, sampleRate: 22_050, bpm: 126, boundaries: [0, 5, 60]).count == 2)
}

@Test func steadyBeatScoresAboveIrregularSoundAtTheSameVolume() throws {
    // Mesmo volume, mesmos ataques por segundo: com batida regular a energia é maior.
    let sr = 22_050.0
    let regular = Synth.clickTrack(bpm: 120, seconds: 20, sampleRate: sr)
    var irregular = [Float](repeating: 0, count: regular.count)
    let kick = Array(Synth.clickTrack(bpm: 120, seconds: 0.4, sampleRate: sr))
    // 40 ataques em 20 s, em instantes sem padrão.
    var seed: UInt32 = 7
    for _ in 0..<40 {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let start = Int(seed % UInt32(regular.count - kick.count))
        for i in 0..<kick.count { irregular[start + i] = max(-1, min(1, irregular[start + i] + kick[i])) }
    }
    let a = try #require(EnergyMeter.breakdown(samples: regular, sampleRate: sr, bpm: 120))
    let b = try #require(EnergyMeter.breakdown(samples: irregular, sampleRate: sr, bpm: 120))
    #expect(a.pulseClarity > 0.6)
    #expect(b.pulseClarity < 0.3)
    #expect(a.level > b.level)
}

@Test func sustainedNoteHasNoPulse() throws {
    // Uma nota longa que varia devagar repete "igual" em qualquer distância; isso não é batida.
    let sr = 22_050.0
    let note = Synth.sine(freq: 220, seconds: 20, sampleRate: sr, amplitude: 0.3)
    let swell = note.enumerated().map { $1 * Float(0.6 + 0.4 * sin(Double($0) / sr * 2 * Double.pi * 0.3)) }
    let parts = try #require(EnergyMeter.breakdown(samples: swell, sampleRate: sr, bpm: 100))
    #expect(parts.pulseClarity < 0.15)
}

@Test func levelCurveCoversTheWholeScale() {
    #expect(EnergyMeter.level(forScore: 0) == 1)
    #expect(EnergyMeter.level(forScore: 1) == 10)
    #expect(EnergyMeter.level(forScore: -3) == 1)
    #expect(EnergyMeter.level(forScore: 7) == 10)
    #expect(EnergyMeter.level(forScore: 0.5) < EnergyMeter.level(forScore: 0.8))
}
