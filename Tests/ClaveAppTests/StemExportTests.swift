import ClaveEngine
import ClaveLibrary
import ClaveStems
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

@MainActor
struct StemExportTests {
    static func samples(_ url: URL) throws -> [Int16] {
        try Data(contentsOf: url).dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    }

    static func track(_ library: DeckLibrary, artist: String = "", title: String? = nil) throws -> Track {
        var track = try #require(library.model.tracks.first { $0.id == library.ids[0] })
        track.artist = artist
        if let title { track.title = title }
        return track
    }

    @Test func namesCarryThePart() throws {
        let library = try DeckLibrary([.init(title: "Título", seconds: 1)])
        #expect(StemExport.fileName(for: try Self.track(library, artist: "Artista"), kind: .voice) == "Artista - Título (voz).wav")
        #expect(StemExport.fileName(for: try Self.track(library), kind: .drums) == "Título (bateria).wav")
        #expect(StemExport.fileName(for: try Self.track(library, artist: "AC/DC", title: "Parte 1: o começo"), kind: .melody)
            == "AC-DC - Parte 1- o começo (melodia).wav")
        // Sem título nem artista, vale o nome do arquivo.
        #expect(StemExport.fileName(for: try Self.track(library, title: " "), kind: .bass) == "deck-0 (baixo).wav")
    }

    @Test func rendersTheAskedParts() throws {
        let library = try DeckLibrary([.init(title: "Faixa", seconds: 1)])
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = StemFixture(seconds: 2)
        let urls = try StemExport.render(
            [.voice, .melody], track: try Self.track(library, artist: "Eu"), audio: fixture.audio, stems: fixture.stems, in: folder)
        #expect(urls.map(\.lastPathComponent) == ["Eu - Faixa (voz).wav", "Eu - Faixa (melodia).wav"])
        // Numa pasta nova, dentro da pasta dada.
        #expect(urls[0].deletingLastPathComponent() == urls[1].deletingLastPathComponent())
        #expect(urls[0].deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        for url in urls {
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
            #expect(size == StemWav.byteCount(frames: fixture.audio.frames))
        }
        // A voz gravada é a voz dos stems.
        let voice = try Self.samples(urls[0])
        #expect(voice[2 * 1_000] == fixture.stems.plane(.voice, channel: 0)[1_000])
    }

    @Test func askingAgainReusesTheFiles() throws {
        let library = try DeckLibrary([.init(title: "Faixa", seconds: 1)])
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = StemFixture(seconds: 2)
        let track = try Self.track(library)
        func stamp(_ url: URL) throws -> Date? {
            try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        }
        let first = try StemExport.render([.voice], track: track, audio: fixture.audio, stems: fixture.stems, in: folder)
        // Envelhece o arquivo, para dar para ver se ele foi gravado de novo.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: first[0].path)
        // Abrir a janela de exportar outra vez não grava tudo de novo: num disco curto, cada parte de uma
        // faixa de 6 minutos são 60 MB.
        let again = try StemExport.render([.voice, .bass], track: track, audio: fixture.audio, stems: fixture.stems, in: folder)
        #expect(again[0] == first[0])
        #expect(try stamp(again[0]) == Date(timeIntervalSince1970: 1_000_000))
        #expect(again[1].deletingLastPathComponent() == first[0].deletingLastPathComponent())
        #expect(FileManager.default.fileExists(atPath: again[1].path))
        // Com o que falta gravar já feito, nem a falta de espaço atrapalha.
        let third = try StemExport.render([.voice, .bass], track: track, audio: fixture.audio, stems: fixture.stems, in: folder, freeSpace: 0)
        #expect(third == again)
        // Um arquivo pela metade (tamanho errado) não é reaproveitado.
        try Data("resto".utf8).write(to: first[0])
        let fixed = try StemExport.render([.voice], track: track, audio: fixture.audio, stems: fixture.stems, in: folder)
        let size = (try FileManager.default.attributesOfItem(atPath: fixed[0].path)[.size] as? NSNumber)?.int64Value
        #expect(size == StemWav.byteCount(frames: fixture.audio.frames))
        // Só uma pasta de exportação para esta faixa.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test func theFourPartsAddUpToTheTrack() throws {
        let library = try DeckLibrary([.init(title: "Faixa", seconds: 1)])
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = StemFixture(seconds: 1)
        let urls = try StemExport.render(
            StemKind.allCases, track: try Self.track(library), audio: fixture.audio, stems: fixture.stems, in: folder)
        let parts = try urls.map(Self.samples)
        var worst = 0
        for index in 0..<fixture.audio.frames {
            let whole = Int((fixture.mix[index] * StemSet.scale).rounded())
            worst = max(worst, abs(parts.reduce(0) { $0 + Int($1[index * 2]) } - whole))
        }
        #expect(worst <= 1)
    }

    @Test func noSpaceIsSaidBeforeWriting() throws {
        let library = try DeckLibrary([.init(title: "Faixa", seconds: 1)])
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = StemFixture(seconds: 1)
        let needed = StemWav.byteCount(frames: fixture.audio.frames) * 2 + MashupExport.margin
        #expect(throws: MashupExportError.notEnoughSpace(needed: needed)) {
            _ = try StemExport.render(
                [.voice, .bass], track: try Self.track(library), audio: fixture.audio, stems: fixture.stems, in: folder, freeSpace: 0)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func savingNeverReplaces() throws {
        let library = try DeckLibrary([.init(title: "Faixa", seconds: 1)])
        let folder = try Fixtures.folder(), destination = try Fixtures.folder()
        defer { [folder, destination].forEach { try? FileManager.default.removeItem(at: $0) } }
        let fixture = StemFixture(seconds: 1)
        let urls = try StemExport.render([.voice], track: try Self.track(library), audio: fixture.audio, stems: fixture.stems, in: folder)
        let first = try MashupExport.copy(urls, to: destination)
        let second = try MashupExport.copy(urls, to: destination)
        #expect(first.map(\.lastPathComponent) == ["Faixa (voz).wav"])
        #expect(second.map(\.lastPathComponent) == ["Faixa (voz) (2).wav"])
    }

    @Test func theAppExportsThePartsOfADeck() async throws {
        let bench = try StemBench()
        let library = try DeckLibrary(DecksStemsModelTests.specs, stems: bench.service)
        // Antes de haver faixa (e stems) no deck, o pedido é recusado com uma frase.
        do {
            _ = try await library.model.stemFiles(StemExportRequest(deck: .a, kinds: [.voice]))
            Issue.record("devia ter recusado")
        } catch let error as MashupExportError {
            #expect(error == .failed("Os stems deste deck ainda não estão prontos."))
        }
        await library.load(0)
        let urls = try await library.model.stemFiles(StemExportRequest(deck: .a, kinds: [.voice, .drums]))
        #expect(urls.map(\.lastPathComponent) == ["Âncora (voz).wav", "Âncora (bateria).wav"])
        // Ficam dentro da pasta temporária dos stems, que some quando o app fecha.
        #expect(urls[0].path.hasPrefix(bench.cache.folder.path))
        library.model.shutDownStems()
        #expect(!FileManager.default.fileExists(atPath: urls[0].path))
    }
}
