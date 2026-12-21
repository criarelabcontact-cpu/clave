import Foundation
import Testing
@testable import ClaveEngine

@Test(arguments: [90.0, 120.0, 128.0, 140.0])
func findsTempoOfClickTrack(bpm: Double) throws {
    let s = Synth.clickTrack(bpm: bpm, seconds: 30, sampleRate: 22_050)
    let t = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    #expect(abs(t.bpm - bpm) <= 0.5)
}

@Test func foldsFastTempoIntoPreferredRange() throws {
    let s = Synth.clickTrack(bpm: 174, seconds: 30, sampleRate: 22_050)
    let t = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    #expect(abs(t.bpm - 87) <= 0.5)
}

@Test func gridLandsOnTheClicks() throws {
    let s = Synth.clickTrack(bpm: 120, seconds: 30, sampleRate: 22_050)   // batidas em 0,0  0,5  1,0 …
    let t = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    let phase = t.firstBeat.truncatingRemainder(dividingBy: 0.5)
    #expect(min(phase, 0.5 - phase) < 0.03)
    #expect(abs(t.nearestBeat(to: 10.07) - 10.0) < 0.03)
}

@Test func gridStaysAlignedOverALongTrack() throws {
    // Em 4 minutos, um erro de 0,1 BPM já desloca a grade em quase meia batida.
    let s = Synth.clickTrack(bpm: 126, seconds: 240, sampleRate: 22_050)
    let t = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    let lastBeat = 500 * 60.0 / 126    // batida 500, em 238,1 s
    #expect(abs(t.nearestBeat(to: lastBeat) - lastBeat) < 0.04)
}

@Test func firstBeatWaitsForTheSoundToStart() throws {
    // 4 segundos de silêncio antes da primeira batida.
    let s = Synth.silence(seconds: 4, sampleRate: 22_050) + Synth.clickTrack(bpm: 120, seconds: 30, sampleRate: 22_050)
    let t = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    #expect(abs(t.firstBeat - 4.0) < 0.04)
}

@Test func returnsNilForSilenceAndShortAudio() {
    #expect(TempoDetector.detect(samples: Synth.silence(seconds: 30, sampleRate: 22_050), sampleRate: 22_050) == nil)
    #expect(TempoDetector.detect(samples: Synth.clickTrack(bpm: 120, seconds: 3, sampleRate: 22_050), sampleRate: 22_050) == nil)
}

@Test func returnsNilWhenThereIsNoPulse() {
    // Uma nota sustentada não tem batida.
    let pad = Synth.sine(freq: 220, seconds: 30, sampleRate: 22_050, amplitude: 0.3)
    #expect(TempoDetector.detect(samples: pad, sampleRate: 22_050) == nil)
}

@Test func picksTheTempoThatLastsLongest() throws {
    // 60 s a 94 BPM só com bumbo, depois 20 s a 128 BPM com bumbo e contratempo: o fim é mais "cheio",
    // mas o andamento da música é o da parte longa.
    let sr = 22_050.0
    let main = Synth.clickTrack(bpm: 94, seconds: 60, sampleRate: sr).map { $0 * 0.6 }
    let kicks = Synth.clickTrack(bpm: 128, seconds: 20, sampleRate: sr)
    let offbeats = Synth.clickTrack(bpm: 256, seconds: 20, sampleRate: sr).map { $0 * 0.5 }
    let outro = zip(kicks, offbeats).map { max(-1, min(1, $0 + $1)) }
    let t = try #require(TempoDetector.detect(samples: main + outro, sampleRate: sr))
    #expect(abs(t.bpm - 94) <= 0.5)
}

@Test(arguments: [0.10, 0.25, 0.40, 0.45])
func gridFollowsAFirstBeatThatComesLate(offset: Double) throws {
    // Um som contínuo desde o começo e o primeiro bumbo só depois de `offset` segundos, a 120 BPM.
    // A grade tem de cair nos bumbos, não no começo do arquivo.
    let sr = 22_050.0
    let kicks = Synth.silence(seconds: offset, sampleRate: sr) + Synth.clickTrack(bpm: 120, seconds: 30, sampleRate: sr)
    let pad = Synth.sine(freq: 220, seconds: 30 + offset, sampleRate: sr, amplitude: 0.05)
    let mix = zip(kicks, pad).map { $0 * 0.8 + $1 }
    let t = try #require(TempoDetector.detect(samples: mix, sampleRate: sr))
    #expect(abs(t.bpm - 120) <= 0.5)
    #expect(abs(t.firstBeat - offset) < 0.03)
    #expect(abs(t.nearestBeat(to: 10 + offset) - (10 + offset)) < 0.03)
}

@Test(arguments: [1.0, 1.2])
func prefersDanceTempoOverTwoThirdsOfIt(accent: Double) throws {
    // 125 BPM com bumbo em toda batida e um acento tão forte quanto ele (ou um pouco mais) a cada batida
    // e meia: ritmo pontuado, comum em house. Os acentos sozinhos sugerem 83,3 BPM, dois terços do
    // andamento de verdade, e sem a preferência por andamentos de pista é esse o valor que sai.
    let sr = 22_050.0
    let kicks = Synth.clickTrack(bpm: 125, seconds: 40, sampleRate: sr).map { $0 * 0.5 }
    let dotted = Synth.clickTrack(bpm: 125 / 1.5, seconds: 40, sampleRate: sr).map { $0 * Float(accent) * 0.5 }
    let mix = zip(kicks, dotted).map { max(-1, min(1, $0 + $1)) }
    let t = try #require(TempoDetector.detect(samples: mix, sampleRate: sr))
    #expect(abs(t.bpm - 125) <= 0.5)
}

@Test func slowTempoStillWinsWhenItIsClearlyTheBeat() throws {
    // 85 BPM puro: a preferência por andamentos de pista não pode inventar 127,5.
    let s = Synth.clickTrack(bpm: 85, seconds: 40, sampleRate: 22_050)
    let t = try #require(TempoDetector.detect(samples: s, sampleRate: 22_050))
    #expect(abs(t.bpm - 85) <= 0.5)
}
