import Foundation
import Testing
@testable import ClaveEngine

// Progressões em notas MIDI, escolhidas para não deixar dúvida entre um tom e o seu relativo:
// i–iv–V–i em menor (com a sensível) e I–IV–V–I em maior.
private let aMinor: [[Int]] = [[57, 60, 64], [50, 53, 57], [52, 56, 59], [57, 60, 64]]   // Am  Dm  E  Am
private let cMajor: [[Int]] = [[48, 52, 55], [53, 57, 60], [55, 59, 62], [48, 52, 55]]   // C   F   G  C

private func transpose(_ chords: [[Int]], by semitones: Int) -> [[Int]] {
    chords.map { $0.map { $0 + semitones } }
}

@Test func findsAMinor() throws {
    let s = Synth.chords(aMinor, secondsEach: 4, sampleRate: 22_050)
    #expect(try #require(KeyDetector.detect(samples: s, sampleRate: 22_050)).key.code == "8A")
}

@Test func findsCMajor() throws {
    let s = Synth.chords(cMajor, secondsEach: 4, sampleRate: 22_050)
    #expect(try #require(KeyDetector.detect(samples: s, sampleRate: 22_050)).key.code == "8B")
}

@Test(arguments: Array(1...11))
func followsTransposition(semitones: Int) throws {
    let minor = Synth.chords(transpose(aMinor, by: semitones), secondsEach: 4, sampleRate: 22_050)
    let major = Synth.chords(transpose(cMajor, by: semitones), secondsEach: 4, sampleRate: 22_050)
    let expectedMinor = MusicalKey(tonic: 9 + semitones, isMinor: true)
    let expectedMajor = MusicalKey(tonic: 0 + semitones, isMinor: false)
    #expect(try #require(KeyDetector.detect(samples: minor, sampleRate: 22_050)).key == expectedMinor)
    #expect(try #require(KeyDetector.detect(samples: major, sampleRate: 22_050)).key == expectedMajor)
}

@Test func transposingTenSemitonesGivesGMinor() throws {
    let s = Synth.chords(transpose(aMinor, by: 10), secondsEach: 4, sampleRate: 22_050)
    #expect(try #require(KeyDetector.detect(samples: s, sampleRate: 22_050)).key.code == "6A")
}

@Test func survivesDetuning() throws {       // tudo 30 centésimos de semitom acima
    let s = Synth.chords(aMinor, secondsEach: 4, sampleRate: 22_050, detuneCents: 30)
    let r = try #require(KeyDetector.detect(samples: s, sampleRate: 22_050))
    #expect(r.key.code == "8A")
    #expect(abs(r.tuningCents - 30) < 12)
}

@Test func keyHoldsWithDrumsOnTop() throws {
    let harmony = Synth.chords(aMinor + aMinor, secondsEach: 4, sampleRate: 22_050)
    let drums = Synth.clickTrack(bpm: 124, seconds: 32, sampleRate: 22_050)
    let mix = zip(harmony, drums).map { $0 * 0.5 + $1 * 0.5 }
    #expect(try #require(KeyDetector.detect(samples: mix, sampleRate: 22_050)).key.code == "8A")
}

@Test func keyIsNilForSilenceAndShortAudio() {
    #expect(KeyDetector.detect(samples: Synth.silence(seconds: 20, sampleRate: 22_050), sampleRate: 22_050) == nil)
    #expect(KeyDetector.detect(samples: Synth.chords(aMinor, secondsEach: 1, sampleRate: 22_050), sampleRate: 22_050) == nil)
}

@Test func whenTheModeIsUnclearMinorWins() throws {
    // Só tônica e quinta (sem a terça, que é a nota que diz se o tom é maior ou menor), como em muita
    // música eletrônica feita de baixo e percussão. Nessa dúvida, vale o menor, que é o caso comum.
    let powerChords: [[Int]] = [[45, 52, 57], [50, 57, 62], [52, 59, 64], [45, 52, 57]]   // A5  D5  E5  A5
    let s = Synth.chords(powerChords, secondsEach: 4, sampleRate: 22_050)
    let r = try #require(KeyDetector.detect(samples: s, sampleRate: 22_050))
    #expect(r.key.code == "8A")
}
