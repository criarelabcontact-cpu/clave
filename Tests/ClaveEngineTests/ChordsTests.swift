@testable import ClaveEngine
import Foundation
import Testing

struct ChordsTests {
    static let am = Chord(root: 9, isMinor: true)
    static let f = Chord(root: 5, isMinor: false)
    static let c = Chord(root: 0, isMinor: false)
    static let g = Chord(root: 7, isMinor: false)
    static let dm = Chord(root: 2, isMinor: true)
    /// Lá menor, Fá, Dó e Sol, em notas MIDI.
    static let notes: [[Int]] = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
    static let aMinor = MusicalKey(tonic: 9, isMinor: true)
    static let cMajor = MusicalKey(tonic: 0, isMinor: false)

    static func loopAudio(turns: Int = 4) -> [Float] {
        Synth.chords(Array(repeating: notes, count: turns).flatMap { $0 }, secondsEach: 2, sampleRate: 22_050)
    }

    /// Eventos de 2 em 2 segundos.
    static func events(_ chords: [Chord?], each: Double = 2) -> [ChordEvent] {
        chords.enumerated().map { ChordEvent(time: Double($0) * each, chord: $1) }
    }

    @Test func detectsAFourChordLoop() {
        let tempo = TempoResult(bpm: 120, firstBeat: 0, confidence: 1)
        let events = ChordDetector.detect(samples: Self.loopAudio(), sampleRate: 22_050, tempo: tempo)
        let heard = events.filter { $0.chord != nil }
        #expect(heard.map(\.chord) == Array(repeating: [Self.am, Self.f, Self.c, Self.g], count: 4).flatMap { $0 })
        for (index, event) in heard.enumerated() {
            #expect(abs(event.time - Double(index) * 2) < 0.6)
        }
    }

    @Test func silenceHasNoChord() {
        let quiet = Synth.silence(seconds: 20, sampleRate: 22_050)
        #expect(ChordDetector.detect(samples: quiet, sampleRate: 22_050, tempo: nil).allSatisfy { $0.chord == nil })
        #expect(ChordDetector.detect(samples: [], sampleRate: 22_050, tempo: nil).isEmpty)
        // Música e depois silêncio: o trecho calado fica marcado como "sem acorde".
        let withTail = Self.loopAudio(turns: 1) + Synth.silence(seconds: 6, sampleRate: 22_050)
        let events = ChordDetector.detect(samples: withTail, sampleRate: 22_050, tempo: nil)
        #expect(events.last?.chord == nil)
        #expect(events.compactMap(\.chord) == [Self.am, Self.f, Self.c, Self.g])
    }

    @Test func worksWithoutABeatGrid() {
        let events = ChordDetector.detect(samples: Self.loopAudio(turns: 2), sampleRate: 22_050, tempo: nil)
        #expect(events.compactMap(\.chord) == [Self.am, Self.f, Self.c, Self.g, Self.am, Self.f, Self.c, Self.g])
    }

    @Test func romanNumeralsInMinorAndMajorKeys() {
        func roman(_ root: Int, _ minor: Bool, _ key: MusicalKey) -> String {
            ChordNotation.roman(Chord(root: root, isMinor: minor), in: key)
        }
        // Em Lá menor.
        #expect(roman(9, true, Self.aMinor) == "i")
        #expect(roman(5, false, Self.aMinor) == "VI")
        #expect(roman(0, false, Self.aMinor) == "III")
        #expect(roman(7, false, Self.aMinor) == "VII")
        #expect(roman(4, false, Self.aMinor) == "V")
        #expect(roman(4, true, Self.aMinor) == "v")
        #expect(roman(2, true, Self.aMinor) == "iv")
        #expect(roman(11, true, Self.aMinor) == "ii")
        #expect(roman(10, false, Self.aMinor) == "♭II")
        #expect(roman(1, true, Self.aMinor) == "♯iii")
        #expect(roman(6, false, Self.aMinor) == "♯VI")
        // Em Dó maior.
        #expect(roman(0, false, Self.cMajor) == "I")
        #expect(roman(9, true, Self.cMajor) == "vi")
        #expect(roman(5, false, Self.cMajor) == "IV")
        #expect(roman(7, false, Self.cMajor) == "V")
        #expect(roman(2, true, Self.cMajor) == "ii")
        #expect(roman(4, true, Self.cMajor) == "iii")
        #expect(roman(11, true, Self.cMajor) == "vii")
        #expect(roman(10, false, Self.cMajor) == "♭VII")
        #expect(roman(3, false, Self.cMajor) == "♭III")
        #expect(roman(8, false, Self.cMajor) == "♭VI")
        #expect(roman(1, false, Self.cMajor) == "♭II")
        #expect(roman(6, true, Self.cMajor) == "♯iv")
        #expect(Self.am.name == "Am")
        #expect(Chord(root: 6, isMinor: false).name == "F#")
        #expect(Chord(root: 14, isMinor: false) == Chord(root: 2, isMinor: false))
    }

    @Test func mainProgressionIsTheMostRepeatedLoop() {
        let (am, f, c, g, dm) = (Self.am, Self.f, Self.c, Self.g, Self.dm)
        #expect(ChordNotation.mainProgression(Self.events([am, f, c, g, am, f, c, g, am, f, c, g, dm])) == [am, f, c, g])
        // Com uma introdução antes e trechos sem acorde no meio.
        #expect(ChordNotation.mainProgression(Self.events([c, am, f, c, g, nil, am, f, c, g, am, nil, f, c, g])) == [am, f, c, g])
        // Volta de três acordes e volta de dois.
        #expect(ChordNotation.mainProgression(Self.events([am, f, g, am, f, g, am, f, g])) == [am, f, g])
        #expect(ChordNotation.mainProgression(Self.events([am, g, am, g, am, g])) == [am, g])
        // Um acorde errado no meio não esconde a volta.
        #expect(ChordNotation.mainProgression(Self.events([am, f, c, g, am, f, dm, g, am, f, c, g, am, f, c, g])) == [am, f, c, g])
    }

    @Test func noisyMusicStillShowsItsMostRepeatedLoop() {
        // Em música de verdade a detecção erra um acorde aqui e ali, e a volta nunca se repete limpa.
        // Vale então a sequência de 4 acordes que mais aparece (pelo menos 3 vezes).
        let (am, f, c, g) = (Self.am, Self.f, Self.c, Self.g)
        let em = Chord(root: 4, isMinor: true)
        let noisy = [f, em, am, em, c, f, em, am, em, g, am, f, em, am, em, c, em, f]
        #expect(ChordNotation.mainProgression(Self.events(noisy)) == [f, em, am, em])
        // Sem sequência de 4 que apareça 3 vezes, vale a de 3; depois a de 2.
        let three = [am, f, c, g, am, f, c, em, am, f, c, Self.dm, g, em]
        #expect(ChordNotation.mainProgression(Self.events(three)) == [am, f, c])
        let two = [am, f, c, am, f, g, am, f, em, c, g]
        #expect(ChordNotation.mainProgression(Self.events(two)) == [am, f])
        // Duas vezes só não basta.
        #expect(ChordNotation.mainProgression(Self.events([am, f, c, am, f, g, em])).isEmpty)
    }

    @Test func nothingRepeatedMeansNoMainProgression() {
        #expect(ChordNotation.mainProgression(Self.events([Self.am, Self.f, Self.c, Self.g, Self.dm])).isEmpty)
        #expect(ChordNotation.mainProgression(Self.events([Self.am])).isEmpty)
        #expect(ChordNotation.mainProgression([]).isEmpty)
        #expect(ChordNotation.mainProgression(Self.events([nil, nil])).isEmpty)
    }

    @Test func beatsPerChangeIsTheMedianGap() {
        let tempo = TempoResult(bpm: 120, firstBeat: 0, confidence: 1)
        let regular = Self.events([Self.am, Self.f, Self.c, Self.g])
        #expect(ChordNotation.beatsPerChange(regular, tempo: tempo) == 4)
        let uneven = [0.0, 2, 4, 6, 14].enumerated().map { ChordEvent(time: $1, chord: Chord(root: $0, isMinor: false)) }
        #expect(ChordNotation.beatsPerChange(uneven, tempo: tempo) == 4)
        #expect(ChordNotation.beatsPerChange(regular, tempo: nil) == nil)
        #expect(ChordNotation.beatsPerChange(Self.events([Self.am, Self.f]), tempo: tempo) == nil)
    }

    @Test func rhythmAndLoopTexts() {
        #expect(ChordNotation.rhythmText(1) == "4 por compasso")
        #expect(ChordNotation.rhythmText(2) == "2 por compasso")
        #expect(ChordNotation.rhythmText(4.1) == "a cada compasso")
        #expect(ChordNotation.rhythmText(8) == "a cada 2 compassos")
        #expect(ChordNotation.rhythmText(16) == "a cada 4 compassos")
        #expect(ChordNotation.rhythmText(6) == "a cada 6 batidas")
        #expect(ChordNotation.rhythmText(nil) == "—")
        #expect(ChordNotation.rhythmText(0) == "—")
        #expect(ChordNotation.rhythmText(Double.nan) == "—")
        let loop = [Self.am, Self.f, Self.c, Self.g]
        #expect(ChordNotation.loopText(loop, in: Self.aMinor) == "i – VI – III – VII")
        #expect(ChordNotation.loopText(loop, in: Self.cMajor) == "vi – IV – I – V")
        #expect(ChordNotation.loopText(loop, in: nil) == "Am – F – C – G")
        #expect(ChordNotation.loopText([], in: Self.aMinor) == "—")
    }

    @Test func chordListRoundTripsAsText() {
        let loop = [Self.am, Self.f, Self.c, Self.g]
        #expect(ChordNotation.encode(loop) == "9m 5 0 7")
        #expect(ChordNotation.decode("9m 5 0 7") == loop)
        #expect(ChordNotation.decode("") == [])
        #expect(ChordNotation.decode("x 99") == [])
        #expect(ChordNotation.decode("9m 12") == [])
        #expect(ChordNotation.encode([]) == "")
    }

    @Test func midiFileHasTempoAndThreeNotesPerChord() throws {
        let events = [
            ChordEvent(time: 0, chord: Self.am), ChordEvent(time: 2, chord: Self.f),
            ChordEvent(time: 4, chord: nil), ChordEvent(time: 6, chord: Self.c),
        ]
        let bytes = [UInt8](ChordMIDI.data(events: events, bpm: 120, end: 8))
        // Cabeçalho: formato 0, uma trilha, 480 pulsos por batida.
        #expect(Array(bytes[0..<14]) == [0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0])
        #expect(Array(bytes[14..<18]) == [0x4D, 0x54, 0x72, 0x6B])
        let length = Int(bytes[18]) << 24 | Int(bytes[19]) << 16 | Int(bytes[20]) << 8 | Int(bytes[21])
        #expect(length == bytes.count - 22)

        // Lê os eventos da trilha.
        var index = 22
        var tick = 0
        var tempoMicros: Int?
        var noteOns: [(tick: Int, note: Int)] = []
        var noteOffs: [(tick: Int, note: Int)] = []
        var ended = false
        while index < bytes.count, !ended {
            var delta = 0
            while true {
                let byte = bytes[index]
                index += 1
                delta = delta << 7 | Int(byte & 0x7F)
                if byte & 0x80 == 0 { break }
            }
            tick += delta
            let status = bytes[index]
            if status == 0xFF {
                let kind = bytes[index + 1], size = Int(bytes[index + 2])
                if kind == 0x51 { tempoMicros = Int(bytes[index + 3]) << 16 | Int(bytes[index + 4]) << 8 | Int(bytes[index + 5]) }
                if kind == 0x2F { ended = true }
                index += 3 + size
            } else {
                if status == 0x90 { noteOns.append((tick, Int(bytes[index + 1]))) }
                if status == 0x80 { noteOffs.append((tick, Int(bytes[index + 1]))) }
                index += 3
            }
        }
        #expect(ended)
        #expect(tempoMicros == 500_000)
        // 120 BPM: 2 segundos = 4 batidas = 1 920 pulsos.
        #expect(noteOns.map(\.tick) == [0, 0, 0, 1_920, 1_920, 1_920, 5_760, 5_760, 5_760])
        #expect(noteOns.map(\.note) == [57, 60, 64, 53, 57, 60, 48, 52, 55])
        #expect(noteOffs.map(\.tick) == [1_920, 1_920, 1_920, 3_840, 3_840, 3_840, 7_680, 7_680, 7_680])
        // Sem acordes, o arquivo ainda é um MIDI válido, só com o andamento.
        let empty = [UInt8](ChordMIDI.data(events: [], bpm: 0, end: 0))
        #expect(Array(empty[0..<4]) == [0x4D, 0x54, 0x68, 0x64])
        #expect(Array(empty.suffix(3)) == [0xFF, 0x2F, 0x00])
    }

    @Test func analysisWithoutChordsStillDecodes() throws {
        func analysis(chords: [ChordEvent]?) -> TrackAnalysis {
            TrackAnalysis(
                fileDuration: 10, analyzedSeconds: 10, tempo: nil, key: nil, energy: 5, cues: [], segmentEnergies: [],
                quality: QualityReport(clippedFraction: 0, peakDb: -1, rmsDb: -12),
                waveform: WaveformPeaks(mins: [-0.5], maxs: [0.5]), chords: chords)
        }
        // O que as fases anteriores gravaram não tem o campo "chords".
        let old = try JSONEncoder().encode(analysis(chords: nil))
        #expect(!String(decoding: old, as: UTF8.self).contains("chords"))
        #expect(try JSONDecoder().decode(TrackAnalysis.self, from: old).chords == nil)
        let new = analysis(chords: Self.events([Self.am, nil, Self.f]))
        #expect(try JSONDecoder().decode(TrackAnalysis.self, from: try JSONEncoder().encode(new)) == new)
    }

    @Test func analyzerFillsInChords() throws {
        let url = try Synth.writeWav(samples: Self.loopAudio(turns: 3), sampleRate: 22_050)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let analysis = try Analyzer.analyze(url: url)
        let chords = try #require(analysis.chords)
        #expect(Array(chords.compactMap(\.chord).prefix(4)) == [Self.am, Self.f, Self.c, Self.g])
    }
}
