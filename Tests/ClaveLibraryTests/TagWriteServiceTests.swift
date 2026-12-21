import ClaveEngine
import ClaveTags
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveLibrary

private struct Library {
    let store: TrackStore
    let settings: SettingsStore
    let service: TagWriteService
    let folder: URL

    init() throws {
        let db = try Database.inMemory()
        store = TrackStore(db: db)
        settings = SettingsStore(db: db)
        service = TagWriteService(store: store, settings: settings)
        folder = try Fixtures.folder()
    }

    /// Põe o arquivo na coleção com uma análise pronta (6A, 124 BPM, energia 6).
    func add(_ url: URL, artist: String = "") throws -> Track {
        var metadata = FileMetadata()
        metadata.title = url.deletingPathExtension().lastPathComponent
        metadata.artist = artist
        let track = try #require(try store.add(path: url.path, metadata: metadata, duration: 1))
        try store.saveAnalysis(sampleAnalysis(bpm: 124, key: "6A", energy: 6), for: track.id)
        return try #require(try store.track(id: track.id))
    }

    func markPending(_ track: Track) throws {
        try store.saveAnalysis(sampleAnalysis(bpm: 124, key: "6A", energy: 6), for: track.id)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
}

@Test func writesAnalysedTracksInAllFormats() async throws {
    let library = try Library()
    let urls = try Fixtures.allFormats(in: library.folder)
    var digests: [URL: Data] = [:]
    for url in urls { digests[url] = try AudioIdentity.decodedDigest(url: url).digest }
    let tracks = try urls.map { try library.add($0) }
    #expect(try library.store.pendingWriteIDs() == tracks.map(\.id))

    let progress = Counter()
    let outcomes = await library.service.write(ids: tracks.map(\.id)) { done, total in progress.add("\(done)/\(total)") }

    #expect(outcomes.map(\.result) == Array(repeating: .written, count: 5))
    #expect(outcomes.map(\.id) == tracks.map(\.id))
    #expect(progress.all == ["1/5", "2/5", "3/5", "4/5", "5/5"])
    for url in urls {
        let tags = try TagFile.read(url: url)
        #expect(tags.comment == "6A - Energy 6", "\(url.lastPathComponent)")
        #expect(tags.key == "6A")
        #expect(tags.bpm == "124")
        #expect(tags.title == "")
        #expect(try AudioIdentity.decodedDigest(url: url).digest == digests[url])
    }
    #expect(try library.store.pendingWriteIDs().isEmpty)
    let after = try #require(try library.store.track(id: tracks[0].id))
    #expect(after.comment == "6A - Energy 6")
    #expect(after.title == "som")
    #expect(try library.store.writtenStamp(for: after.id) == "6A - Energy 6")
}

@Test func secondWriteTouchesNoFile() async throws {
    let library = try Library()
    let tracks = try Fixtures.allFormats(in: library.folder).map { try library.add($0) }
    _ = await library.service.write(ids: tracks.map(\.id))
    let hashes = try tracks.map { try Fixtures.sha($0.url) }
    for track in tracks { try library.markPending(track) }
    #expect(try library.store.pendingWriteIDs().count == 5)

    let outcomes = await library.service.write(ids: tracks.map(\.id))
    #expect(outcomes.map(\.result) == Array(repeating: .unchanged, count: 5))
    #expect(try tracks.map { try Fixtures.sha($0.url) } == hashes)
    #expect(try library.store.pendingWriteIDs().isEmpty)
}

@Test func missingFileIsReportedAndOthersContinue() async throws {
    let library = try Library()
    let gone = try library.add(try Fixtures.mp3(in: library.folder, name: "sumiu.mp3"))
    let here = try library.add(try Fixtures.wav(in: library.folder))
    try FileManager.default.removeItem(at: gone.url)
    let outcomes = await library.service.write(ids: [gone.id, here.id, 999])
    #expect(outcomes.map(\.result) == [.failed("Arquivo não encontrado."), .written])
    #expect(outcomes.first?.title == "sumiu")
    #expect(try library.store.pendingWriteIDs() == [gone.id])
}

@Test func wrongExtensionGetsAClearMessage() async throws {
    let library = try Library()
    let liar = library.folder.appendingPathComponent("mentira.mp3")
    try FileManager.default.copyItem(at: Fixtures.m4a(in: library.folder), to: liar)
    let before = try Fixtures.sha(liar)
    let track = try library.add(liar)
    let outcomes = await library.service.write(ids: [track.id])
    #expect(outcomes.map(\.result) == [.failed("A extensão do arquivo não bate com o conteúdo dele. Não gravei.")])
    #expect(try Fixtures.sha(liar) == before)
    #expect(try library.store.track(id: track.id)?.pendingWrite == true)
}

@Test func handEditsReachTheFile() async throws {
    let library = try Library()
    let track = try library.add(try Fixtures.flac(in: library.folder))
    var edit = TrackEdit()
    edit.title = "Novo título"
    edit.genre = "House"
    edit.key = MusicalKey(code: "3B")
    try library.store.edit(ids: [track.id], edit)

    let outcomes = await library.service.write(ids: [track.id])
    #expect(outcomes.map(\.result) == [.written])
    let tags = try TagFile.read(url: track.url)
    #expect(tags.title == "Novo título")
    #expect(tags.genre == "House")
    #expect(tags.key == "3B")
    #expect(tags.comment == "3B - Energy 6")
    let after = try #require(try library.store.track(id: track.id))
    #expect(after.manualFields == [.key])
    #expect(!after.pendingWrite)
}

@Test func databaseShowsWhatWasWrittenAndKeepsTheRest() async throws {
    let library = try Library()
    var options = WriteSettings()
    options.position = .beforeTitle
    library.settings.writeSettings = options
    // O artista está na tabela mas não numa tag que o Clave leia (caso do MP3 só com a tag antiga).
    let track = try library.add(try Fixtures.mp3(in: library.folder), artist: "Fulano")
    _ = await library.service.write(ids: [track.id])
    let after = try #require(try library.store.track(id: track.id))
    #expect(after.title == "6A - Energy 6 - som")
    #expect(after.artist == "Fulano")
    #expect(try TagFile.read(url: track.url).title == "6A - Energy 6 - som")
    #expect(try TagFile.read(url: track.url).artist == "")
}

@Test func changedSettingsMoveTheStampInTheFile() async throws {
    let library = try Library()
    let track = try library.add(try Fixtures.m4a(in: library.folder))
    _ = await library.service.write(ids: [track.id])
    #expect(try TagFile.read(url: track.url).comment == "6A - Energy 6")

    var options = WriteSettings()
    options.position = .afterTitle
    options.content = .keyBpmEnergy
    options.leadingZero = true
    library.settings.writeSettings = options
    library.settings.keyDisplay = .both
    let outcomes = await library.service.write(ids: [track.id])
    #expect(outcomes.map(\.result) == [.written])
    let tags = try TagFile.read(url: track.url)
    #expect(tags.comment == "")
    #expect(tags.title == "som - 06A/\(MusicalKey(code: "6A")!.name) - 124 - Energy 6")
    #expect(tags.key == "06A")
}

@Test func coverStyleEndsUpInTheFileAndComesBack() async throws {
    let library = try Library()
    let url = try Fixtures.aiff(in: library.folder)
    let key = MusicalKey(code: "6A")!
    // Uma capa de verdade já no arquivo, antes de ele entrar na coleção.
    let original = try #require(CoverRenderer.render(original: nil, key: key, keyText: "X", energy: nil, style: .light))
    var seed = TagChanges()
    seed.artwork = .set(original)
    try SafeTagWriter.apply(seed, to: url)
    let track = try library.add(url)

    var options = WriteSettings()
    options.coverStyle = .dark
    library.settings.writeSettings = options
    #expect(await library.service.write(ids: [track.id]).map(\.result) == [.written])
    var tags = try TagFile.read(url: url)
    #expect(tags.coverMark == "dark|6A|6")
    #expect(tags.backupArtwork == original)
    #expect(tags.artwork != original)
    #expect(tags.artwork?.starts(with: [0xFF, 0xD8]) == true)
    let thumbnail = try #require(try library.store.artwork(for: track.id))
    #expect(thumbnail.starts(with: [0xFF, 0xD8]))

    library.settings.writeSettings = WriteSettings()
    #expect(await library.service.write(ids: [track.id]).map(\.result) == [.written])
    tags = try TagFile.read(url: url)
    #expect(tags.artwork == original)
    #expect(tags.backupArtwork == nil)
    #expect(tags.coverMark == "")

    // Arquivo sem capa: a capa gerada entra e, ao voltar para a original, sai.
    let bare = try library.add(try Fixtures.wav(in: library.folder))
    library.settings.writeSettings = options
    _ = await library.service.write(ids: [bare.id])
    #expect(try TagFile.read(url: bare.url).artwork != nil)
    #expect(try library.store.artwork(for: bare.id) != nil)
    library.settings.writeSettings = WriteSettings()
    _ = await library.service.write(ids: [bare.id])
    #expect(try TagFile.read(url: bare.url).artwork == nil)
    #expect(try library.store.artwork(for: bare.id) == nil)
}

@Test func importedWavKeepsItsOwnTitleAfterWriting() async throws {
    // O caminho inteiro, como no app: importar (leitor da Apple), analisar, gravar. Um WAV que só tem
    // título e artista na lista INFO continua mostrando os dois para o leitor da Apple depois de gravado.
    let library = try Library()
    func le32(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)] }
    func chunk(_ id: String, _ data: [UInt8]) -> [UInt8] { Array(id.utf8) + le32(data.count) + data + (data.count % 2 == 1 ? [0] : []) }
    func info(_ id: String, _ text: String) -> [UInt8] { chunk(id, Array(text.utf8) + [0]) }
    let format: [UInt8] = [1, 0, 1, 0] + le32(8000) + le32(8000) + [1, 0, 8, 0]
    let audio = (0..<8000).map { UInt8(128 + Int(40 * sin(Double($0) / 5))) }
    let body = Array("WAVE".utf8) + chunk("fmt ", format)
        + chunk("LIST", Array("INFO".utf8) + info("INAM", "Titulo INFO") + info("IART", "Artista INFO")) + chunk("data", audio)
    let url = library.folder.appendingPathComponent("TRACK_00001.wav")
    try Data(Array("RIFF".utf8) + le32(body.count) + body).write(to: url)

    _ = try await Importer.importFiles([url], into: library.store)
    let imported = try #require(try library.store.tracks(TrackFilter()).first)
    #expect(imported.title == "Titulo INFO")
    #expect(imported.artist == "Artista INFO")
    try library.store.saveAnalysis(sampleAnalysis(bpm: 124, key: "6A", energy: 6), for: imported.id)

    #expect(await library.service.write(ids: [imported.id]).map(\.result) == [.written])
    let seen = await MetadataReader.read(url: url).metadata
    #expect(seen.title == "Titulo INFO")
    #expect(seen.artist == "Artista INFO")
    #expect(seen.comment == "6A - Energy 6")
    let after = try #require(try library.store.track(id: imported.id))
    #expect(after.title == "Titulo INFO")
    #expect(after.artist == "Artista INFO")
    #expect(try TagFile.read(url: url).key == "6A")
}
