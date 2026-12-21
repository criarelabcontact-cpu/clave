import Foundation
import Testing
@testable import ClaveEngine

private let aMinorProgression: [[Int]] = [[57, 60, 64], [50, 53, 57], [52, 56, 59], [57, 60, 64]]   // Am  Dm  E  Am

@Test func analyzesAFileEndToEnd() throws {
    let sr = 22_050.0
    let drums = Synth.clickTrack(bpm: 124, seconds: 40, sampleRate: sr)
    let harmony = Synth.chords(aMinorProgression, secondsEach: 10, sampleRate: sr)
    let url = try Synth.writeWav(samples: zip(drums, harmony).map { $0 * 0.6 + $1 * 0.4 }, sampleRate: sr)
    let a = try Analyzer.analyze(url: url)
    #expect(abs(try #require(a.tempo).bpm - 124) <= 0.5)
    #expect(try #require(a.key).key.code == "8A")
    #expect((1...10).contains(try #require(a.energy)))
    #expect(!a.cues.isEmpty)
    #expect(a.segmentEnergies.count == a.cues.count)
    #expect(a.waveform.maxs.count == 1_200)
    #expect(abs(a.fileDuration - 40) < 0.1)
    #expect(abs(a.analyzedSeconds - 40) < 0.1)
}

@Test func analysisSurvivesJsonRoundTrip() throws {
    let url = try Synth.writeWav(samples: Synth.clickTrack(bpm: 120, seconds: 20, sampleRate: 22_050), sampleRate: 22_050)
    let a = try Analyzer.analyze(url: url)
    let decoded = try JSONDecoder().decode(TrackAnalysis.self, from: JSONEncoder().encode(a))
    #expect(decoded == a)
}

@Test func silentFileGivesEmptyResultsWithoutThrowing() throws {
    let url = try Synth.writeWav(samples: Synth.silence(seconds: 20, sampleRate: 22_050), sampleRate: 22_050)
    let a = try Analyzer.analyze(url: url)
    #expect(a.tempo == nil && a.key == nil && a.energy == nil && a.cues.isEmpty && a.segmentEnergies.isEmpty)
    #expect(a.quality.needsImprovement)
}

@Test func threeSecondClipGivesEmptyResults() throws {
    let url = try Synth.writeWav(samples: Synth.clickTrack(bpm: 120, seconds: 3, sampleRate: 22_050), sampleRate: 22_050)
    let a = try Analyzer.analyze(url: url)
    #expect(a.tempo == nil && a.key == nil)
    #expect(a.cues.count <= 1)
    #expect(a.segmentEnergies.count == a.cues.count)
}

@Test func longFileIsCappedButWaveformCoversAll() throws {
    // 20 s de bumbo, 20 s de silêncio, 20 s de bumbo; a análise só pode ler os primeiros 20 s.
    let sr = 22_050.0
    let samples = Synth.clickTrack(bpm: 120, seconds: 20, sampleRate: sr)
        + Synth.silence(seconds: 20, sampleRate: sr)
        + Synth.clickTrack(bpm: 120, seconds: 20, sampleRate: sr)
    let url = try Synth.writeWav(samples: samples, sampleRate: sr)
    let a = try Analyzer.analyze(url: url, maxSeconds: 20)
    #expect(a.analyzedSeconds <= 20.5)
    #expect(abs(a.fileDuration - 60) < 0.5)
    #expect(a.cues.allSatisfy { $0.time <= 20 })
    // A forma de onda cobre o arquivo inteiro: som no primeiro e no último terço, silêncio no meio.
    #expect(a.waveform.maxs[100] > 0.3)
    #expect(a.waveform.maxs[600] < 0.01)
    #expect(a.waveform.maxs[1_100] > 0.3)
}

@Test func corruptFileThrows() throws {
    let bad = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    try Data().write(to: bad)
    #expect(throws: AudioDecodeError.self) { try Analyzer.analyze(url: bad) }
}

@Test func qualityIsMeasuredAtTheOriginalSampleRate() throws {
    // Onda quadrada no limite: distorcida. A reamostragem para análise esconderia isso.
    let clipped = Synth.sine(freq: 100, seconds: 10, sampleRate: 44_100, amplitude: 8).map { max(-1, min(1, $0)) }
    let url = try Synth.writeWav(samples: clipped, sampleRate: 44_100)
    let a = try Analyzer.analyze(url: url)
    #expect(a.quality.clippedFraction > 0.5)
    #expect(a.quality.needsImprovement)
}

@Test func errorsBecomeMessagesInPortuguese() {
    #expect(userMessage(for: AudioDecodeError.unreadable) == "Não consegui ler este arquivo de áudio.")
    #expect(userMessage(for: AudioDecodeError.empty) == "O arquivo está vazio.")
    #expect(userMessage(for: CocoaError(.fileNoSuchFile)) == "Arquivo não encontrado.")
    #expect(userMessage(for: CocoaError(.fileReadNoSuchFile)) == "Arquivo não encontrado.")
    struct Odd: Error {}
    #expect(userMessage(for: Odd()).hasPrefix("Erro ao analisar"))
}

@Test func reanalysisKeepsHandMadeCues() throws {
    let sr = 22_050.0
    let samples = Synth.clickTrack(bpm: 120, seconds: 32, sampleRate: sr)
        + Synth.sine(freq: 220, seconds: 16, sampleRate: sr, amplitude: 0.2)
        + Synth.clickTrack(bpm: 120, seconds: 32, sampleRate: sr)
    let url = try Synth.writeWav(samples: samples, sampleRate: sr)
    let mine = CuePoint(time: 12.3, name: "antigo", isAutomatic: false)
    let a = try Analyzer.analyze(url: url, keeping: [mine])

    let kept = try #require(a.cues.first { $0.id == mine.id })
    #expect(kept.time == 12.3)
    #expect(!kept.isAutomatic)
    #expect(a.cues.count <= CueDetector.maxCues)
    #expect(a.cues.map(\.time) == a.cues.map(\.time).sorted())
    #expect(a.cues.map(\.name) == (1...a.cues.count).map { "Cue \($0)" })
    #expect(a.segmentEnergies.count == a.cues.count)
    // Nenhum cue automático colado no cue do dono.
    #expect(a.cues.allSatisfy { $0.id == mine.id || abs($0.time - 12.3) >= CueDetector.minSpacingSeconds })
    // As mudanças de trecho continuam marcadas.
    #expect(a.cues.contains { $0.isAutomatic && abs($0.time - 32) < 1 })
}

@Test func handMadeCuesHavePriorityWhenThereAreTooMany() throws {
    let url = try Synth.writeWav(samples: Synth.clickTrack(bpm: 120, seconds: 120, sampleRate: 22_050), sampleRate: 22_050)
    let mine = (0..<8).map { CuePoint(time: 3 + Double($0) * 13, name: "m", isAutomatic: false) }
    let a = try Analyzer.analyze(url: url, keeping: mine)
    #expect(Set(a.cues.map(\.id)) == Set(mine.map(\.id)))
}

@Test func segmentsPastTheAnalyzedPartHaveNoEnergy() {
    // 20 s de som analisado; um cue em 30 s fica além. Zero quer dizer "sem medida".
    let samples = Synth.clickTrack(bpm: 120, seconds: 20, sampleRate: 22_050)
    let cues = [0.0, 10, 30].map { CuePoint(time: $0, name: "c") }
    let energies = Analyzer.segmentEnergies(
        samples: samples, sampleRate: 22_050, bpm: 120, cues: cues, analyzedSeconds: 20)
    #expect(energies.count == 3)
    #expect(energies[0] >= 1 && energies[1] >= 1)
    #expect(energies[2] == 0)
}

@Test func strayInvalidSamplesAreSilencedNotFatal() throws {
    // Arquivos recuperados de disco com defeito trazem amostras impossíveis no meio do áudio bom.
    var samples = Synth.clickTrack(bpm: 120, seconds: 20, sampleRate: 22_050)
    samples[1_000] = .nan
    samples[2_000] = .infinity
    samples[3_000] = -.infinity
    samples[4_000] = 3.2e34
    let url = try Synth.writeFloatWav(samples: samples, sampleRate: 22_050)
    let a = try Analyzer.analyze(url: url)
    #expect(a.waveform.maxs.allSatisfy { $0.isFinite && $0 <= 1.5 })
    #expect(a.waveform.mins.allSatisfy { $0.isFinite && $0 >= -1.5 })
    #expect(a.quality.peakDb.isFinite && a.quality.peakDb < 6)
    #expect(a.quality.rmsDb.isFinite && a.quality.rmsDb > -60)
    #expect(abs(try #require(a.tempo).bpm - 120) <= 0.5)
    // O resultado tem de poder ser gravado (JSON não aceita valores não finitos).
    #expect(throws: Never.self) { try JSONEncoder().encode(a) }
}

@Test func mostlyGarbageFileIsReportedAsCorrupt() throws {
    var samples = Synth.clickTrack(bpm: 120, seconds: 10, sampleRate: 22_050)
    for index in stride(from: 0, to: samples.count, by: 3) {
        samples[index] = index % 2 == 0 ? .nan : 1e30
    }
    let url = try Synth.writeFloatWav(samples: samples, sampleRate: 22_050)
    #expect(throws: AudioDecodeError.corrupt) { try Analyzer.analyze(url: url) }
    #expect(userMessage(for: AudioDecodeError.corrupt) == "O áudio deste arquivo está corrompido.")
}
