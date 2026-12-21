import ClaveEngine
import ClaveLibrary
import ClaveTags
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

/// Um collection.nml do Traktor que conhece a primeira faixa da coleção de teste.
@MainActor
private func traktorCollection(_ library: TestLibrary) throws -> URL {
    let path = try library.url(0)
    let dir = "/:" + path.deletingLastPathComponent().pathComponents.dropFirst().joined(separator: "/:") + "/:"
    let nml = """
    <?xml version="1.0" encoding="UTF-8" standalone="no" ?>
    <NML VERSION="19"><COLLECTION ENTRIES="1">
    <ENTRY TITLE="Uma"><LOCATION DIR="\(dir)" FILE="\(path.lastPathComponent)" VOLUME="Macintosh HD" VOLUMEID="Macintosh HD"></LOCATION></ENTRY>
    </COLLECTION>
    <PLAYLISTS><NODE TYPE="FOLDER" NAME="$ROOT"><SUBNODES COUNT="0"></SUBNODES></NODE></PLAYLISTS>
    </NML>
    """
    let url = library.folder.appendingPathComponent("collection.nml")
    try Data(nml.utf8).write(to: url)
    return url
}

@MainActor
@Test func seratoAndTraktorStartDisabled() throws {
    let library = try TestLibrary(titles: ["Uma"], cueTimes: [0.2], mp3: true)
    let model = library.model
    #expect(model.exportSettings.seratoEnabled == false)
    #expect(model.exportSettings.traktorEnabled == false)
    let before = try Fixtures.sha(try library.url(0))
    // Desligados, os pedidos não fazem nada.
    model.requestSeratoCues()
    #expect(model.pendingSeratoRequest == false)
    model.exportToTraktor(collection: try traktorCollection(library))
    #expect(try Fixtures.sha(try library.url(0)) == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { $0.hasSuffix(".bak") }.isEmpty)
}

@MainActor
@Test func seratoCuesNeedConfirmationAndReport() async throws {
    let library = try TestLibrary(titles: ["Uma"], cueTimes: [0.2, 0.6], mp3: true)
    let model = library.model
    model.exportSettings.seratoEnabled = true
    let url = try library.url(0)
    let before = try Fixtures.sha(url)

    model.requestSeratoCues()
    #expect(model.pendingSeratoRequest)
    #expect(try Fixtures.sha(url) == before)

    await model.confirmSeratoCues()
    #expect(model.pendingSeratoRequest == false)
    let markers = try SeratoMarkers2(frameData: try #require(try TagFile.read(url: url).seratoMarkers2))
    #expect(markers.cues.map(\.milliseconds) == [200, 600])
    #expect(model.otherDJMessage?.contains("1 arquivo gravado") == true)
    #expect(!model.isWriting)
}

@MainActor
@Test func seratoSaysWhatItDoesNotCover() async throws {
    let library = try TestLibrary(titles: ["Uma"], cueTimes: [0.2])
    let model = library.model
    model.exportSettings.seratoEnabled = true
    model.requestSeratoCues()
    await model.confirmSeratoCues()
    #expect(model.otherDJMessage?.contains("1 em formato que o Clave não grava para o Serato") == true)

    let playlist = try model.playlistStore.create(name: "Set")
    try model.playlistStore.add(trackIDs: library.ids, to: playlist.id)
    model.writeSeratoCrates(to: library.folder.appendingPathComponent("_Serato_"))
    #expect(model.otherDJMessage?.contains("1 crate criado") == true)
    #expect(FileManager.default.fileExists(atPath: library.folder.appendingPathComponent("_Serato_/Subcrates/Clave%%Set.crate").path))
}

@MainActor
@Test func traktorExportReportsBackupAndCounts() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2])
    let model = library.model
    model.exportSettings.traktorEnabled = true
    let collection = try traktorCollection(library)

    model.exportToTraktor(collection: collection)
    let message = try #require(model.otherDJMessage)
    #expect(message.contains("1 faixa ganhou cues"))
    #expect(message.contains("1 não está na coleção do Traktor"))
    #expect(message.contains("Cópia de segurança: collection.nml.clave-"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { $0.hasSuffix(".bak") }.count == 1)
    #expect(String(decoding: try Data(contentsOf: collection), as: UTF8.self).contains("CUE_V2"))

    model.exportToTraktor(collection: collection)
    #expect(model.otherDJMessage?.hasPrefix("Nada mudou no Traktor") == true)

    let wrong = library.folder.appendingPathComponent("outro.nml")
    try Data("<html/>".utf8).write(to: wrong)
    model.exportToTraktor(collection: wrong)
    #expect(model.otherDJMessage == "Este arquivo não é uma coleção do Traktor (collection.nml). Nada foi alterado.")
}


@MainActor
@Test func seratoWriteCanBeStoppedAndLetsTheAppQuit() async throws {
    let library = try TestLibrary(titles: ["Uma", "Duas", "Três"], cueTimes: [0.2, 0.6], mp3: true)
    let model = library.model
    model.exportSettings.seratoEnabled = true
    model.requestSeratoCues()
    let task = try #require(model.startSeratoCues())
    #expect(model.isWriting)
    var quit = false
    // Fechar o app no meio: ele espera a faixa em curso e então deixa sair.
    #expect(model.finishWritingBeforeQuit { quit = true })
    await task.value
    #expect(quit)
    #expect(!model.isWriting)
    #expect(model.otherDJMessage?.hasPrefix("Serato:") == true)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { $0.contains(".clave-") }
    #expect(leftovers.isEmpty)
}
