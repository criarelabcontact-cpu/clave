import ClaveEngine
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveLibrary

@Test func importerAcceptsOggAndReadsItsComments() async throws {
    let folder = try Fixtures.folder()
    _ = try Fixtures.ogg(in: folder)
    let store = try makeStore()
    _ = try await Importer.importFiles([folder], into: store)
    let track = try #require(try store.tracks(TrackFilter()).first)
    #expect(track.title == "Titulo OGG")
    #expect(track.artist == "Artista OGG")
    #expect(track.genre == "House")
    #expect(track.comment == "nota do ogg")
    #expect(track.format == "ogg")
    #expect(abs(track.duration - 1.0) < 0.05)
}

@Test func writingTagsToOggIsRefusedPolitely() async throws {
    let folder = try Fixtures.folder()
    let ogg = try Fixtures.ogg(in: folder)
    let db = try Database.inMemory()
    let store = TrackStore(db: db)
    let service = TagWriteService(store: store, settings: SettingsStore(db: db))
    let track = try #require(try store.add(path: ogg.path, metadata: FileMetadata(), duration: 1))
    try store.saveAnalysis(sampleAnalysis(), for: track.id)
    let before = try Fixtures.sha(ogg)
    let outcomes = await service.write(ids: [track.id])
    #expect(outcomes.map(\.result) == [.failed("O Clave não grava tags neste tipo de arquivo.")])
    #expect(try Fixtures.sha(ogg) == before)
}
