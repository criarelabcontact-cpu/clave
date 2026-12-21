import AVFoundation
import ClaveEngine
import ClaveLibrary
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

@MainActor
struct MashupExportTests {
    static func file(_ name: String, in folder: URL, text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    static func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    static func read(_ url: URL) throws -> (left: [Float], frames: Int, settings: [String: Any]) {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let left = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        return (left, Int(file.length), file.fileFormat.settings)
    }

    // MARK: - Copiar

    @Test func copyNeverOverwrites() throws {
        let source = try Fixtures.folder(), destination = try Fixtures.folder()
        defer { [source, destination].forEach { try? FileManager.default.removeItem(at: $0) } }
        let first = try Self.file("Faixa A.wav", in: source, text: "som da faixa A")
        let second = try Self.file("Faixa B.mp3", in: source, text: "som da faixa B")
        // Já existe na pasta de destino um arquivo do dono com o mesmo nome.
        let owned = try Self.file("Faixa A.wav", in: destination, text: "arquivo que já estava aqui")

        let copied = try MashupExport.copy([first, second], to: destination)
        #expect(copied.map(\.lastPathComponent) == ["Faixa A (2).wav", "Faixa B.mp3"])
        #expect(try String(contentsOf: owned, encoding: .utf8) == "arquivo que já estava aqui")
        #expect(try String(contentsOf: copied[0], encoding: .utf8) == "som da faixa A")
        // De novo: mais uma cópia, com outro número.
        let again = try MashupExport.copy([first, first], to: destination)
        #expect(again.map(\.lastPathComponent) == ["Faixa A (3).wav", "Faixa A (4).wav"])
        #expect(try Self.names(in: destination) == ["Faixa A (2).wav", "Faixa A (3).wav", "Faixa A (4).wav", "Faixa A.wav", "Faixa B.mp3"])
    }

    @Test func copyRefusesWhenThereIsNoSpaceAndCopiesNothing() throws {
        let source = try Fixtures.folder(), destination = try Fixtures.folder()
        defer { [source, destination].forEach { try? FileManager.default.removeItem(at: $0) } }
        let first = try Self.file("a.wav", in: source, text: String(repeating: "x", count: 4_000))
        let second = try Self.file("b.wav", in: source, text: String(repeating: "y", count: 6_000))
        #expect(throws: MashupExportError.notEnoughSpace(needed: 10_000 + MashupExport.margin)) {
            try MashupExport.copy([first, second], to: destination, freeSpace: 5_000)
        }
        #expect(try Self.names(in: destination).isEmpty)
        // Com espaço, copia.
        #expect(try MashupExport.copy([first, second], to: destination, freeSpace: 10_000 + MashupExport.margin).count == 2)
    }

    @Test func copyLeavesOriginalsUntouched() throws {
        let source = try Fixtures.folder(), destination = try Fixtures.folder()
        defer { [source, destination].forEach { try? FileManager.default.removeItem(at: $0) } }
        let original = try Fixtures.mp3(in: source)
        let before = try Fixtures.sha(original)
        let modified = try FileManager.default.attributesOfItem(atPath: original.path)[.modificationDate] as? Date
        let copied = try MashupExport.copy([original], to: destination)
        #expect(try Fixtures.sha(original) == before)
        #expect(try Fixtures.sha(copied[0]) == before)
        #expect(try FileManager.default.attributesOfItem(atPath: original.path)[.modificationDate] as? Date == modified)
        // Copiar para a própria pasta do original também não o troca.
        let beside = try MashupExport.copy([original], to: source)
        #expect(beside[0].lastPathComponent == "som (2).mp3")
        #expect(try Fixtures.sha(original) == before)
    }

    @Test func missingSourceIsNamed() throws {
        let source = try Fixtures.folder(), destination = try Fixtures.folder()
        defer { [source, destination].forEach { try? FileManager.default.removeItem(at: $0) } }
        let present = try Self.file("presente.wav", in: source, text: "som")
        #expect(throws: MashupExportError.missingFile("sumiu.wav")) {
            try MashupExport.copy([present, source.appendingPathComponent("sumiu.wav")], to: destination)
        }
        // Nada é copiado quando falta um dos arquivos.
        #expect(try Self.names(in: destination).isEmpty)
        #expect(MashupExport.userMessage(MashupExportError.missingFile("sumiu.wav")) == "Não encontrei o arquivo “sumiu.wav”.")
        #expect(MashupExport.userMessage(MashupExportError.notEnoughSpace(needed: 300_000_000)).contains("286 MB"))
        // Pasta de destino que não existe.
        #expect(throws: (any Error).self) { try MashupExport.copy([present], to: destination.appendingPathComponent("não existe")) }
    }

    // MARK: - Versão ajustada

    @Test func renderChangesTempoAndKeepsPitchClass() async throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Estalos a 120 BPM, 5 % mais rápidos: o arquivo encolhe e as batidas ficam a cada 0,476 s.
        let clicks = folder.appendingPathComponent("estalos.wav")
        try DeckSound.write([DeckSound.clicks(bpm: 120, seconds: 10)], sampleRate: 44_100, to: clicks)
        let faster = folder.appendingPathComponent("mais rápido.wav")
        try await MashupExport.render(clicks, rate: 1.05, semitones: 0, to: faster)
        let result = try Self.read(faster)
        let resultSeconds = Double(result.frames) / 44_100
        #expect(abs(resultSeconds - 10 / 1.05) < 0.01)
        #expect(result.settings[AVSampleRateKey] as? Double == 44_100)
        #expect(result.settings[AVNumberOfChannelsKey] as? Int == 2)
        #expect(result.settings[AVLinearPCMBitDepthKey] as? Int == 16)
        let peaks = DeckSound.peaks(result.left, every: 22_050 / 1.05)
        #expect(peaks.count >= 18)
        // A primeira batida fica no começo do arquivo (o atraso do processamento foi descontado)…
        #expect((peaks.first ?? 9_999) < 400)
        // …e as outras, de 0,476 em 0,476 s.
        let spans = zip(peaks.dropFirst(), peaks).map { Double($0 - $1) }
        let averageSpan = spans.reduce(0, +) / Double(spans.count)
        #expect(abs(averageSpan - 22_050 / 1.05) < 5)

        // Lá de 440 Hz dois semitons acima: Si de 494 Hz, com a mesma duração.
        let tone = folder.appendingPathComponent("tom.wav")
        try DeckSound.write([DeckSound.sine(440, seconds: 4)], sampleRate: 44_100, to: tone)
        let higher = folder.appendingPathComponent("mais agudo.wav")
        try await MashupExport.render(tone, rate: 1, semitones: 2, to: higher)
        let shifted = try Self.read(higher)
        let shiftedSeconds = Double(shifted.frames) / 44_100
        #expect(abs(shiftedSeconds - 4) < 0.01)
        #expect(abs(DeckSound.frequency(shifted.left[44_100..<132_300]) - 493.9) < 6)
        // Os originais não foram tocados, e não sobrou arquivo provisório.
        #expect(try Self.names(in: folder) == ["estalos.wav", "mais agudo.wav", "mais rápido.wav", "tom.wav"])
        let frames: Double = (10 / 1.05 * 44_100).rounded(.up)
        let expectedSize: Int64 = Int64(frames) * 4 + 4_096
        #expect(MashupExport.renderedSize(duration: 10, rate: 1.05) == expectedSize)
    }

    @Test func renderRefusesWithoutSpaceAndLeavesNothingBehind() async throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("faixa.wav")
        try DeckSound.write([DeckSound.sine(440, seconds: 2)], sampleRate: 44_100, to: source)
        let destination = folder.appendingPathComponent("ajustada.wav")
        let needed = MashupExport.renderedSize(duration: 2, rate: 1) + MashupExport.margin
        await #expect(throws: MashupExportError.notEnoughSpace(needed: needed)) {
            try await MashupExport.render(source, rate: 1, semitones: 0, to: destination, freeSpace: needed - 1)
        }
        #expect(try Self.names(in: folder) == ["faixa.wav"])
        // Arquivo que não é áudio, ou que sumiu: erro com nome, nada pela metade.
        let garbage = try Self.file("lixo.wav", in: folder, text: "não é som")
        await #expect(throws: MashupExportError.failed("Não consegui ler “lixo.wav”.")) {
            try await MashupExport.render(garbage, rate: 1, semitones: 0, to: destination)
        }
        await #expect(throws: MashupExportError.missingFile("sumiu.wav")) {
            try await MashupExport.render(folder.appendingPathComponent("sumiu.wav"), rate: 1, semitones: 0, to: destination)
        }
        #expect(try Self.names(in: folder) == ["faixa.wav", "lixo.wav"])
    }

    @Test func longTrackIsRefusedForTheAdjustedVersion() async throws {
        // Achado da revisão: uma faixa mais longa que o limite do deck saía cortada, sem aviso.
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("gravação longa.wav")
        try DeckSound.write([DeckSound.sine(440, seconds: 3)], sampleRate: 44_100, to: source)
        let destination = folder.appendingPathComponent("ajustada.wav")
        await #expect(throws: MashupExportError.failed("“gravação longa.wav” é longa demais para a versão ajustada (o limite é de 1 segundo).")) {
            try await MashupExport.render(source, rate: 1, semitones: 0, to: destination, maxSeconds: 1)
        }
        #expect(try Self.names(in: folder) == ["gravação longa.wav"])
        #expect(MashupExport.limitText(900) == "15 minutos")
        #expect(MashupExport.limitText(90) == "90 segundos")
    }

    @Test func renderNeverOverwrites() async throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("faixa.wav")
        try DeckSound.write([DeckSound.sine(440, seconds: 1)], sampleRate: 44_100, to: source)
        let owned = try Self.file("já existe.wav", in: folder, text: "arquivo do dono")
        await #expect(throws: MashupExportError.failed("Já existe um arquivo chamado “já existe.wav”.")) {
            try await MashupExport.render(source, rate: 1, semitones: 0, to: owned)
        }
        #expect(try String(contentsOf: owned, encoding: .utf8) == "arquivo do dono")
        #expect(try Self.names(in: folder) == ["faixa.wav", "já existe.wav"])
    }

    @Test func staleTemporariesAreRemoved() throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let stale = folder.appendingPathComponent(MashupExport.temporaryPrefix + "velho")
        let recent = folder.appendingPathComponent(MashupExport.temporaryPrefix + "novo")
        let other = folder.appendingPathComponent("outra-coisa")
        for url in [stale, recent, other] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url.appendingPathComponent("a.wav"))
        }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7_200)], ofItemAtPath: stale.path)
        MashupExport.removeStaleTemporaries(in: folder, olderThan: 3_600)
        #expect(try Self.names(in: folder) == [MashupExport.temporaryPrefix + "novo", "outra-coisa"])
    }

    @Test func renderedNamesSayTempoAndKey() async throws {
        let library = try DeckLibrary([DeckLibrary.Spec(title: "Noite / Dia: parte 2", key: "5A", bpm: 120, seconds: 2)])
        let track = try #require(library.model.tracks.first)
        #expect(MashupExport.renderedName(for: track, bpm: 124, key: MusicalKey(code: "12A")) == "Noite - Dia- parte 2 (124 BPM 12A).wav")
        #expect(MashupExport.renderedName(for: track, bpm: 123.5, key: nil) == "Noite - Dia- parte 2 (123,5 BPM).wav")
        #expect(MashupExport.renderedName(for: track, bpm: nil, key: nil) == "Noite - Dia- parte 2.wav")
    }

    // MARK: - Pelo app

    @Test func mashupFilesAreTheOriginalsOrAdjustedCopies() async throws {
        let library = try DeckLibrary([
            DeckLibrary.Spec(title: "Âncora", key: "12A", bpm: 120, seconds: 6),
            DeckLibrary.Spec(title: "Parceira", key: "5A", bpm: 126, seconds: 6),
        ])
        let model = library.model
        try model.mashupStore.save(trackA: library.ids[0], trackB: library.ids[1], shiftA: 0, shiftB: 1, masterBPM: 123)
        model.reload()
        let mashup = try #require(model.mashups.first)
        let originals = [mashup.trackA.url, mashup.trackB.url]
        let hashes = try originals.map { try Fixtures.sha($0) }

        // O padrão: os arquivos como estão.
        #expect(try await model.mashupFiles(mashup, adjusted: false) == originals)

        // A opção: cópias em WAV já no BPM e no tom do mashup, numa pasta temporária.
        let adjusted = try await model.mashupFiles(mashup, adjusted: true)
        #expect(adjusted.map(\.lastPathComponent) == ["Âncora (123 BPM 12A).wav", "Parceira (123 BPM 12A).wav"])
        #expect(adjusted[0].deletingLastPathComponent().lastPathComponent.hasPrefix(MashupExport.temporaryPrefix))
        let firstSeconds = Double(try Self.read(adjusted[0]).frames) / 44_100
        let secondSeconds = Double(try Self.read(adjusted[1]).frames) / 44_100
        let firstExpected: Double = 6 * 120.0 / 123, secondExpected: Double = 6 * 126.0 / 123
        #expect(abs(firstSeconds - firstExpected) < 0.01)
        #expect(abs(secondSeconds - secondExpected) < 0.01)
        #expect(try originals.map { try Fixtures.sha($0) } == hashes)

        // Salvar numa pasta copia, sem escrever por cima.
        let destination = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: destination) }
        #expect(model.saveCopies(adjusted, to: destination))
        #expect(model.saveCopies(adjusted, to: destination))
        #expect(try Self.names(in: destination).count == 4)
        #expect(model.statusMessage == "2 arquivos salvos em \(destination.lastPathComponent).")

        // As cópias ajustadas ficam guardadas enquanto o app está aberto: o dono pode ter arrastado ou copiado
        // uma delas para outro programa. Pedir de novo faz outra leva, sem apagar a primeira.
        let again = try await model.mashupFiles(mashup, adjusted: true)
        #expect(again[0].deletingLastPathComponent() != adjusted[0].deletingLastPathComponent())
        #expect(FileManager.default.fileExists(atPath: adjusted[0].path))
        #expect(FileManager.default.fileExists(atPath: again[1].path))
        // Ao sair do app, tudo é apagado.
        model.discardMashupTemporaries()
        #expect(!FileManager.default.fileExists(atPath: adjusted[0].deletingLastPathComponent().path))
        #expect(!FileManager.default.fileExists(atPath: again[0].deletingLastPathComponent().path))

        // Faixa sem arquivo: o erro diz qual.
        try FileManager.default.removeItem(at: originals[1])
        await #expect(throws: MashupExportError.missingFile("deck-1.wav")) { try await model.mashupFiles(mashup, adjusted: false) }
        await #expect(throws: MashupExportError.missingFile("deck-1.wav")) { try await model.mashupFiles(mashup, adjusted: true) }
        #expect(!model.saveCopies(originals, to: destination))
        #expect(model.statusMessage == "Não encontrei o arquivo “deck-1.wav”.")
    }

    @Test func midiExportWritesTheStoredChords() async throws {
        let library = try DeckLibrary([
            DeckLibrary.Spec(title: "Com acordes", key: "8A", bpm: 120, seconds: 8),
            DeckLibrary.Spec(title: "Sem acordes", key: "8A", bpm: 120, seconds: 8),
        ])
        let model = library.model
        let events = [
            ChordEvent(time: 0, chord: Chord(root: 9, isMinor: true)), ChordEvent(time: 2, chord: Chord(root: 5, isMinor: false)),
            ChordEvent(time: 4, chord: nil), ChordEvent(time: 6, chord: Chord(root: 0, isMinor: false)),
        ]
        try model.trackStore.saveChords(events, for: library.ids[0])
        let destination = library.folder.appendingPathComponent("acordes.mid")
        #expect(model.exportChordsAsMIDI(library.ids[0], to: destination))
        let bytes = [UInt8](try Data(contentsOf: destination))
        #expect(Array(bytes[0..<4]) == [0x4D, 0x54, 0x68, 0x64])
        #expect(bytes == [UInt8](ChordMIDI.data(events: events, bpm: 120, end: 8)))
        #expect(model.statusMessage == "Acordes salvos em acordes.mid.")
        // Faixa sem acordes: avisa e não cria arquivo.
        let empty = library.folder.appendingPathComponent("vazio.mid")
        #expect(!model.exportChordsAsMIDI(library.ids[1], to: empty))
        #expect(!FileManager.default.fileExists(atPath: empty.path))
        #expect(model.statusMessage == "Esta faixa não tem acordes para exportar.")
    }
}
