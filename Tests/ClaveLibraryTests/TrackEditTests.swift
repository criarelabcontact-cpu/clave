import ClaveEngine
import ClaveTags
import Foundation
import Testing
@testable import ClaveLibrary

private func key(_ code: String) -> MusicalKey { MusicalKey(code: code)! }

/// Uma faixa analisada e já "gravada", para os testes partirem de uma faixa sem pendência.
private func settledTrack(_ store: TrackStore, _ name: String) throws -> Track {
    let track = try addTrack(store, name, analysis: sampleAnalysis())
    try store.markWritten(id: track.id, written: nil, stamp: "", artwork: nil)
    return try #require(try store.track(id: track.id))
}

@Test func oldDatabaseGainsTheNewColumns() throws {
    let url = try TestAudio.temporaryFolder().appendingPathComponent("antigo.sqlite")
    do {
        let old = try Database(url: url, schemaVersion: 1)
        try old.run { connection in
            try connection.execute("INSERT INTO track (path, title, added_at, state) VALUES ('/a.mp3', 'Pronta', 0, 'ready')")
            try connection.execute("INSERT INTO track (path, title, added_at, state) VALUES ('/b.mp3', 'Na fila', 0, 'queued')")
            #expect(throws: (any Error).self) { try connection.query("SELECT pending_write FROM track") }
        }
    }
    let store = TrackStore(db: try Database(url: url))
    let tracks = try store.tracks(TrackFilter(), sort: .title, ascending: true)
    #expect(tracks.map(\.title) == ["Na fila", "Pronta"])
    #expect(tracks.map(\.pendingWrite) == [false, true])
    #expect(tracks.allSatisfy { $0.manualFields.isEmpty })
    #expect(try store.writtenStamp(for: tracks[1].id) == nil)
}

@Test func editingMarksFieldsAndPending() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    #expect(!track.pendingWrite)

    var edit = TrackEdit()
    edit.title = "  Novo título "
    edit.key = key("5A")
    edit.bpm = 100
    edit.energy = 9
    try store.edit(ids: [track.id], edit)

    let after = try #require(try store.track(id: track.id))
    #expect(after.title == "Novo título")
    #expect(after.key == key("5A"))
    #expect(after.bpm == 100)
    #expect(after.energy == 9)
    #expect(after.manualFields == [.title, .key, .bpm, .energy])
    #expect(after.pendingWrite)
    // A ordenação por tom segue o valor editado.
    let other = try addTrack(store, "Outra", analysis: sampleAnalysis(key: "1A"))
    #expect(try store.tracks(TrackFilter(), sort: .key, ascending: true).map(\.id) == [other.id, track.id])
}

@Test func editAppliesToSeveralTracks() throws {
    let store = try makeStore()
    let a = try settledTrack(store, "A"), b = try settledTrack(store, "B"), c = try settledTrack(store, "C")
    var edit = TrackEdit()
    edit.genre = "House"
    edit.comment = "do set de sábado"
    try store.edit(ids: [a.id, b.id], edit)
    #expect(try store.track(id: a.id)?.genre == "House")
    #expect(try store.track(id: b.id)?.comment == "do set de sábado")
    #expect(try store.track(id: c.id)?.genre == "")
    #expect(try store.track(id: c.id)?.pendingWrite == false)
    #expect(try store.genres() == ["House"])
}

@Test func reanalysisKeepsHandEditedKeyBpmEnergy() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    var edit = TrackEdit()
    edit.key = key("5A")
    try store.edit(ids: [track.id], edit)
    try store.saveAnalysis(sampleAnalysis(bpm: 130, key: "8A", energy: 3), for: track.id)

    let after = try #require(try store.track(id: track.id))
    #expect(after.key == key("5A"))
    #expect(after.bpm == 130)
    #expect(after.energy == 3)
    #expect(after.manualFields == [.key])
    #expect(try store.analysis(for: track.id)?.key?.key == key("8A"))
}

@Test func analysisMarksTheTrackAsPending() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    try store.saveAnalysis(sampleAnalysis(), for: track.id)
    #expect(try store.track(id: track.id)?.pendingWrite == true)
}

@Test func resetGoesBackToDetectedValue() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    var edit = TrackEdit()
    edit.key = key("5A")
    edit.bpm = 62
    edit.energy = 2
    try store.edit(ids: [track.id], edit)

    var reset = TrackEdit()
    reset.resetToDetected = [.key, .bpm]
    try store.edit(ids: [track.id], reset)
    let after = try #require(try store.track(id: track.id))
    #expect(after.key == key("8A"))
    #expect(after.bpm == 124)
    #expect(after.energy == 2)
    #expect(after.manualFields == [.energy])

    // Faixa sem análise: voltar ao detectado deixa o campo vazio.
    let raw = try addTrack(store, "Crua")
    var both = TrackEdit()
    both.energy = 7
    try store.edit(ids: [raw.id], both)
    var back = TrackEdit()
    back.resetToDetected = [.energy]
    try store.edit(ids: [raw.id], back)
    #expect(try store.track(id: raw.id)?.energy == nil)
}

@Test func invalidValuesAreClampedOrIgnored() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    func apply(_ change: (inout TrackEdit) -> Void) throws -> Track {
        var edit = TrackEdit()
        change(&edit)
        try store.edit(ids: [track.id], edit)
        return try #require(try store.track(id: track.id))
    }
    #expect(try apply { $0.title = "   " }.title == "Faixa")
    #expect(try apply { $0.bpm = 1000 }.bpm == 400)
    #expect(try apply { $0.bpm = 3 }.bpm == 20)
    #expect(try apply { $0.bpm = .nan }.bpm == 20)
    #expect(try apply { $0.energy = 0 }.energy == 1)
    #expect(try apply { $0.energy = 99 }.energy == 10)
    #expect(try apply { $0.artist = "" }.artist == "")
}

@Test func emptyEditChangesNothing() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    try store.edit(ids: [track.id], TrackEdit())
    #expect(TrackEdit().isEmpty)
    #expect(try store.track(id: track.id) == track)
}

@Test func pendingListAndCount() throws {
    let store = try makeStore()
    let pending = try addTrack(store, "Analisada", analysis: sampleAnalysis())
    _ = try addTrack(store, "Sem análise")
    _ = try settledTrack(store, "Já gravada")
    var filter = TrackFilter()
    filter.list = .pendingWrite
    #expect(try store.tracks(filter).map(\.id) == [pending.id])
    #expect(try store.counts().pendingWrite == 1)
    #expect(try store.pendingWriteIDs() == [pending.id])
}

@Test func markWrittenMirrorsFileAndClearsPending() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    var edit = TrackEdit()
    edit.title = "Editado"
    edit.artist = "Artista"
    edit.key = key("5A")
    try store.edit(ids: [track.id], edit)

    // O que o Clave escreveu no arquivo: só esses campos passam para o banco.
    var written = TagChanges()
    written.title = "5A - Energy 6 - Editado"
    written.album = "Disco"
    written.genre = "House"
    written.comment = "como ficou no arquivo"
    try store.markWritten(id: track.id, written: written, stamp: "5A - Energy 6", artwork: Data([1, 2, 3]))

    let after = try #require(try store.track(id: track.id))
    #expect(after.title == "5A - Energy 6 - Editado")
    #expect(after.artist == "Artista")
    #expect(after.album == "Disco")
    #expect(after.genre == "House")
    #expect(after.comment == "como ficou no arquivo")
    #expect(!after.pendingWrite)
    #expect(after.manualFields == [.key])
    #expect(try store.writtenStamp(for: track.id) == "5A - Energy 6")
    #expect(try store.artwork(for: track.id) == Data([1, 2, 3]))
    var filter = TrackFilter()
    filter.search = "energy 6"
    #expect(try store.tracks(filter).map(\.id) == [track.id])

    // Título apagado no arquivo: o nome mostrado na tabela continua. Capa vazia = ficou sem capa.
    var erased = TagChanges()
    erased.title = ""
    erased.album = ""
    try store.markWritten(id: track.id, written: erased, stamp: "", artwork: Data())
    #expect(try store.track(id: track.id)?.title == "5A - Energy 6 - Editado")
    #expect(try store.track(id: track.id)?.album == "")
    #expect(try store.artwork(for: track.id) == nil)
}

@Test func searchFindsEditedText() throws {
    let store = try makeStore()
    let track = try settledTrack(store, "Faixa")
    var edit = TrackEdit()
    edit.artist = "Björk"
    try store.edit(ids: [track.id], edit)
    var filter = TrackFilter()
    filter.search = "bjork"
    #expect(try store.tracks(filter).map(\.id) == [track.id])
}

@Test func analysedTracksCanBeMarkedPendingAgain() throws {
    let store = try makeStore()
    let ready = try settledTrack(store, "Pronta")
    let raw = try addTrack(store, "Sem análise")
    try store.markAnalysedPending()
    #expect(try store.track(id: ready.id)?.pendingWrite == true)
    #expect(try store.track(id: raw.id)?.pendingWrite == false)
}
