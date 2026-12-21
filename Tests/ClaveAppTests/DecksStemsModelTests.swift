import ClaveEngine
import ClaveLibrary
import ClaveStems
import Foundation
import Testing
@testable import ClaveApp

@MainActor
struct DecksStemsModelTests {
    typealias Spec = DeckLibrary.Spec

    static let specs = [
        Spec(title: "Âncora", key: "12A", bpm: 124, seconds: 12),
        Spec(title: "Mesmo tom", key: "12A", bpm: 124, seconds: 10),
        Spec(title: "Vizinha", key: "11A", bpm: 126, seconds: 8),
    ]

    static func library(_ bench: StemBench) throws -> DeckLibrary {
        try DeckLibrary(specs, stems: bench.service)
    }

    static func rms(_ samples: [Float]) -> Double {
        (samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, samples.count))).squareRoot()
    }

    @Test func loadingATrackSeparatesIt() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        #expect(library.decks.state(.a).stemStatus == .none)
        await library.load(0)
        let decks = library.decks
        #expect(decks.state(.a).stemStatus == .ready)
        #expect(decks.state(.b).stemStatus == .ready)
        #expect(decks.engine.stems(.a)?.frames == decks.engine.audio(.a)?.frames)
        #expect(decks.engine.stems(.b)?.frames == decks.engine.audio(.b)?.frames)
        #expect(decks.state(.a).stemLevels == [1, 1, 1, 1])
        #expect(decks.state(.a).stemEnabled == [true, true, true, true])
        library.model.shutDownStems()
    }

    @Test func changingTheTrackStartsOver() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        await library.load(0)
        let decks = library.decks
        decks.setStemLevel(0.3, .voice, for: .a)
        decks.setStemEnabled(false, .drums, for: .a)
        let old = decks.engine.stems(.a)
        await library.load(1)
        #expect(decks.state(.a).track?.title == "Mesmo tom")
        #expect(decks.state(.a).stemLevels == [1, 1, 1, 1])
        #expect(decks.state(.a).stemEnabled == [true, true, true, true])
        #expect(decks.engine.stemGains(.a) == [1, 1, 1, 1])
        #expect(decks.state(.a).stemStatus == .ready)
        #expect(decks.engine.stems(.a) !== old)
        #expect(decks.engine.stems(.a)?.frames == decks.engine.audio(.a)?.frames)
        library.model.shutDownStems()
    }

    @Test func levelsAndSwitchesReachTheEngine() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        await library.load(0)
        let decks = library.decks
        decks.setStemLevel(0.5, .voice, for: .a)
        #expect(decks.engine.stemGains(.a) == [0.5, 1, 1, 1])
        #expect(decks.state(.a).stemLevels == [0.5, 1, 1, 1])
        // Desligar uma parte zera o som dela, mas guarda o nível para quando voltar.
        decks.setStemEnabled(false, .voice, for: .a)
        #expect(decks.engine.stemGains(.a) == [0, 1, 1, 1])
        #expect(decks.state(.a).stemLevels == [0.5, 1, 1, 1])
        #expect(decks.state(.a).stemEnabled == [false, true, true, true])
        decks.setStemEnabled(true, .voice, for: .a)
        #expect(decks.engine.stemGains(.a) == [0.5, 1, 1, 1])
        decks.setStemLevel(7, .bass, for: .a)
        decks.setStemLevel(-1, .drums, for: .a)
        #expect(decks.state(.a).stemLevels == [0.5, 1, 1, 0])
        // O deck B não foi tocado.
        #expect(decks.engine.stemGains(.b) == [1, 1, 1, 1])
        library.model.shutDownStems()
    }

    @Test func presetsSetTheSwitches() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        await library.load(0)
        let decks = library.decks
        decks.setStemLevel(0.4, .voice, for: .b)
        decks.applyStemPreset(.onlyVoice, for: .b)
        #expect(decks.state(.b).stemEnabled == [true, false, false, false])
        #expect(decks.engine.stemGains(.b) == [0.4, 0, 0, 0])
        decks.applyStemPreset(.withoutVoice, for: .b)
        #expect(decks.state(.b).stemEnabled == [false, true, true, true])
        decks.applyStemPreset(.onlyDrums, for: .b)
        #expect(decks.state(.b).stemEnabled == [false, false, false, true])
        decks.applyStemPreset(.withoutDrums, for: .b)
        #expect(decks.state(.b).stemEnabled == [true, true, true, false])
        // "Todas as partes" religa tudo e devolve os níveis ao cheio.
        decks.applyStemPreset(.all, for: .b)
        #expect(decks.state(.b).stemEnabled == [true, true, true, true])
        #expect(decks.state(.b).stemLevels == [1, 1, 1, 1])
        #expect(decks.engine.stemGains(.b) == [1, 1, 1, 1])
        library.model.shutDownStems()
    }

    @Test func theVoiceAloneAndWithoutIt() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        await library.load(0)
        let decks = library.decks
        decks.engine.crossfader = 0              // só o deck A
        decks.togglePlay(.a)
        let whole = Self.rms(try library.play(1).left)
        #expect(whole > 0.01)
        // No modelo de mentira a voz é a faixa inteira: só a voz soa igual, sem a voz fica silêncio.
        decks.applyStemPreset(.onlyVoice, for: .a)
        _ = try library.play(0.3)
        #expect(abs(Self.rms(try library.play(1).left) - whole) < whole * 0.2)
        decks.applyStemPreset(.withoutVoice, for: .a)
        _ = try library.play(0.3)
        #expect(Self.rms(try library.play(1).left) < whole * 0.02)
        library.model.shutDownStems()
    }

    @Test func stemsDoNotBreakTheBeatMatch() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        await library.load(0)
        let decks = library.decks
        decks.toggleTest()
        try library.play(2)
        #expect(try DecksModelTests.beatOffset(decks) < 0.01)
        decks.applyStemPreset(.withoutVoice, for: .a)
        decks.setStemLevel(0.2, .bass, for: .b)
        try library.play(2)
        decks.applyStemPreset(.all, for: .a)
        try library.play(2)
        #expect(decks.isTesting)
        #expect(try DecksModelTests.beatOffset(decks) < 0.01)
        library.model.shutDownStems()
    }

    @Test func withoutAServiceTheDeckSaysSo() async throws {
        let library = try DeckLibrary(Self.specs)
        await library.load(0)
        let decks = library.decks
        #expect(decks.state(.a).stemStatus == .unavailable("O separador de stems não está instalado."))
        // Os controles não fazem mal nenhum sem stems.
        decks.setStemLevel(0.2, .voice, for: .a)
        decks.applyStemPreset(.onlyVoice, for: .a)
        decks.separateStems(.a)
        #expect(decks.engine.stems(.a) == nil)
    }

    @Test func automaticOffWaitsForTheButton() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        library.model.stemsAutomatic = false
        await library.load(0)
        let decks = library.decks
        #expect(decks.state(.a).stemStatus == .idle)
        #expect(decks.engine.stems(.a) == nil)
        #expect(bench.model.calls == 0)
        decks.separateStems(.a)
        await decks.settle()
        #expect(decks.state(.a).stemStatus == .ready)
        #expect(decks.state(.b).stemStatus == .idle)
        // O ajuste fica guardado.
        #expect(library.model.stemsAutomatic == false)
        library.model.shutDownStems()
    }

    @Test func changingTracksQuicklyKeepsOnlyTheLast() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.03), delay: .milliseconds(30))
        let library = try Self.library(bench)
        let decks = library.decks
        decks.load(trackID: library.ids[0], on: .a)
        decks.load(trackID: library.ids[1], on: .a)
        decks.load(trackID: library.ids[2], on: .a)
        await decks.settle()
        #expect(decks.state(.a).track?.title == "Vizinha")
        #expect(decks.state(.a).stemStatus == .ready)
        #expect(decks.engine.stems(.a)?.frames == decks.engine.audio(.a)?.frames)
        #expect(decks.engine.audio(.a)?.frames == 8 * 44_100)
        library.model.shutDownStems()
    }

    @Test func emptyingTheDeckCancels() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.05), delay: .milliseconds(20))
        let library = try Self.library(bench)
        let decks = library.decks
        decks.load(trackID: library.ids[0], on: .a)
        // A faixa sai da coleção antes de os stems ficarem prontos.
        decks.collectionChanged(removed: [library.ids[0]])
        await decks.settle()
        #expect(decks.state(.a).track == nil)
        #expect(decks.state(.a).stemStatus == .none)
        #expect(decks.engine.stems(.a) == nil)
        library.model.shutDownStems()
    }

    @Test func moveBToAKeepsTheStems() async throws {
        let bench = try StemBench()
        let library = try Self.library(bench)
        await library.load(0)
        let decks = library.decks
        let moved = decks.state(.b).track?.title
        let callsBefore = bench.model.calls
        decks.setStemLevel(0.2, .voice, for: .b)
        decks.moveBToA()
        await decks.settle()
        #expect(decks.state(.a).track?.title == moved)
        #expect(decks.state(.a).stemStatus == .ready)
        #expect(decks.engine.stems(.a)?.frames == decks.engine.audio(.a)?.frames)
        // A faixa que mudou de deck não é separada de novo: vem da pasta temporária.
        #expect(bench.model.calls - callsBefore <= (decks.state(.b).track == nil ? 0 : 3))
        // Deck novo, níveis cheios.
        #expect(decks.state(.a).stemLevels == [1, 1, 1, 1])
        library.model.shutDownStems()
    }
}
