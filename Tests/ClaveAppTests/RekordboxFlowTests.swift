import ClaveEngine
import ClaveLibrary
import Foundation
import Testing
@testable import ClaveApp

/// Grava na pasta da coleção de teste um XML "exportado do rekordbox" em que a primeira faixa já tem um cue.
@MainActor
private func rekordboxFile(_ library: TestLibrary, secondTrackMarkedToo: Bool = false, product: String = "rekordbox") throws -> URL {
    let location = RekordboxLibrary.location(forPath: try library.url(0).path)
    let second = secondTrackMarkedToo ? """
        <TRACK TrackID="8" Name="Marcada depois" Location="\(RekordboxLibrary.location(forPath: try library.url(1).path))">
          <POSITION_MARK Name="" Type="0" Start="0.500" Num="0"/>
        </TRACK>
    """ : ""
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <DJ_PLAYLISTS Version="1.0.0">
      <PRODUCT Name="\(product)" Version="7.0.5" Company="AlphaTheta"/>
      <COLLECTION Entries="1">
        <TRACK TrackID="7" Name="Já marcada" Location="\(location)" Tonality="1A">
          <TEMPO Inizio="0.000" Bpm="124.00" Metro="4/4" Battito="1"/>
          <POSITION_MARK Name="" Type="0" Start="0.250" Num="0"/>
        </TRACK>
    \(second)
      </COLLECTION>
      <PLAYLISTS><NODE Type="0" Name="ROOT" Count="0"/></PLAYLISTS>
    </DJ_PLAYLISTS>
    """
    let url = library.folder.appendingPathComponent("rekordbox.xml")
    try Data(xml.utf8).write(to: url)
    return url
}

@MainActor
@Test func loadingTheXMLShowsWhatWillBeExported() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2, 0.6])
    let model = library.model
    #expect(model.rekordboxPreview == nil)
    let url = try rekordboxFile(library)
    model.loadRekordboxXML(url)
    #expect(model.rekordboxPreview == RekordboxExportSummary(exported: 1, keptExistingCues: 1, newToRekordbox: 1, withoutCues: 0, playlists: 0))
    #expect(model.rekordboxXMLName == "rekordbox.xml")
    #expect(model.rekordboxMessage == nil)
    #expect(model.settings.exportSettings.rekordboxXMLPath == url.path)
}

@MainActor
@Test func wrongFileIsExplained() throws {
    let library = try TestLibrary(titles: ["Uma"], cueTimes: [0.2])
    let other = library.folder.appendingPathComponent("outro.xml")
    try Data("<html/>".utf8).write(to: other)
    library.model.loadRekordboxXML(other)
    #expect(library.model.rekordboxPreview == nil)
    #expect(library.model.rekordboxMessage?.contains("não é uma coleção exportada pelo rekordbox") == true)
    #expect(library.model.writeRekordboxXML(to: library.folder.appendingPathComponent("saida.xml")) == false)
    #expect(!FileManager.default.fileExists(atPath: library.folder.appendingPathComponent("saida.xml").path))
}

@MainActor
@Test func writesTheXMLAndNeverOverTheOwnersFile() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2, 0.6])
    let model = library.model
    let source = try rekordboxFile(library)
    let before = try Data(contentsOf: source)
    model.loadRekordboxXML(source)

    let destination = library.folder.appendingPathComponent("Clave para rekordbox.xml")
    #expect(model.writeRekordboxXML(to: destination))
    let written = try RekordboxLibrary(data: try Data(contentsOf: destination), allowingClaveOutput: true)
    #expect(written.tracks.count == 1)
    #expect(written.tracks[0].path == (try library.url(1).path))
    #expect(written.tracks[0].value("Tonality") == "6A")
    #expect(model.rekordboxMessage?.contains("Clave para rekordbox.xml") == true)

    // O arquivo que o dono exportou do rekordbox nunca é sobrescrito.
    #expect(model.writeRekordboxXML(to: source) == false)
    #expect(try Data(contentsOf: source) == before)
}

@MainActor
@Test func optionsChangeThePreview() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2, 0.6])
    let model = library.model
    model.loadRekordboxXML(try rekordboxFile(library))
    model.exportSettings.rekordbox.replaceExistingCues = true
    #expect(model.rekordboxPreview?.exported == 2)
    #expect(model.rekordboxPreview?.keptExistingCues == 0)
    #expect(model.settings.exportSettings.rekordbox.replaceExistingCues)

    // Com playlists do Clave, elas entram na conta.
    let playlist = try model.playlistStore.create(name: "Set")
    try model.playlistStore.add(trackIDs: library.ids, to: playlist.id)
    model.openRekordboxSheet()
    #expect(model.showRekordboxSheet)
    #expect(model.rekordboxPreview?.playlists == 1)
}

@MainActor
@Test func nothingToExportIsSaidInsteadOfWritingAnEmptyFile() throws {
    let library = try TestLibrary(titles: ["Uma"])
    let model = library.model
    model.loadRekordboxXML(try rekordboxFile(library))
    let destination = library.folder.appendingPathComponent("vazio.xml")
    #expect(model.writeRekordboxXML(to: destination) == false)
    #expect(model.rekordboxMessage == "Não há nada para levar: nenhuma faixa do Clave tem cues novos para o rekordbox.")
    #expect(!FileManager.default.fileExists(atPath: destination.path))
}


@MainActor
@Test func changedXMLOnDiskIsRereadWhenTheSheetOpensAndBeforeSaving() throws {
    // O dono importa, mexe nos cues no rekordbox e exporta de novo por cima do mesmo arquivo. O Clave tem
    // de ler a versão nova, senão manda de volta faixas que agora já têm cue.
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2, 0.6])
    let model = library.model
    let url = try rekordboxFile(library)
    model.loadRekordboxXML(url)
    #expect(model.rekordboxPreview?.exported == 1)

    _ = try rekordboxFile(library, secondTrackMarkedToo: true)
    model.openRekordboxSheet()
    #expect(model.rekordboxPreview?.exported == 0)
    #expect(model.rekordboxPreview?.keptExistingCues == 2)
    #expect(model.rekordboxXMLDate != nil)

    // Mesmo sem reabrir a janela, salvar usa o que está no disco agora.
    _ = try rekordboxFile(library)
    let destination = library.folder.appendingPathComponent("saida.xml")
    #expect(model.writeRekordboxXML(to: destination))
    #expect(try RekordboxLibrary(data: try Data(contentsOf: destination), allowingClaveOutput: true).tracks.count == 1)
    _ = try rekordboxFile(library, secondTrackMarkedToo: true)
    let second = library.folder.appendingPathComponent("saida-2.xml")
    #expect(model.writeRekordboxXML(to: second) == false)
    #expect(!FileManager.default.fileExists(atPath: second.path))

    // O arquivo sumiu: a janela diz isso em vez de usar o que tinha na memória.
    try FileManager.default.removeItem(at: url)
    model.openRekordboxSheet()
    #expect(model.rekordboxPreview == nil)
    #expect(model.writeRekordboxXML(to: second) == false)
}

@MainActor
@Test func xmlOlderThanTheLastExportIsFlagged() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2, 0.6])
    let model = library.model
    let url = try rekordboxFile(library)
    model.loadRekordboxXML(url)
    #expect(model.rekordboxWarning == nil)
    #expect(model.writeRekordboxXML(to: library.folder.appendingPathComponent("saida.xml")))

    // O XML do rekordbox é de antes do último arquivo gerado pelo Clave: pode estar desatualizado.
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: url.path)
    model.openRekordboxSheet()
    #expect(model.rekordboxWarning?.contains("exporte a coleção de novo") == true)

    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)
    model.openRekordboxSheet()
    #expect(model.rekordboxWarning == nil)
}

@MainActor
@Test func claveOwnXMLAndEmptyCollectionsAreNotTakenForTheOwnersCollection() throws {
    let library = try TestLibrary(titles: ["Uma"], cueTimes: [0.2])
    let model = library.model
    model.loadRekordboxXML(try rekordboxFile(library, product: "Clave"))
    #expect(model.rekordboxPreview == nil)
    #expect(model.rekordboxMessage?.contains("foi gerado pelo Clave") == true)

    let empty = library.folder.appendingPathComponent("vazio.xml")
    try Data("<DJ_PLAYLISTS Version=\"1.0.0\"><PRODUCT Name=\"rekordbox\"/><COLLECTION Entries=\"0\"></COLLECTION></DJ_PLAYLISTS>".utf8).write(to: empty)
    model.loadRekordboxXML(empty)
    #expect(model.rekordboxWarning?.contains("não tem nenhuma faixa") == true)
}

@MainActor
@Test func overwriteGuardIgnoresCaseAndReplaceGoesBackToOff() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], cueTimes: [0.2, 0.6])
    let model = library.model
    let source = try rekordboxFile(library)
    let before = try Data(contentsOf: source)
    model.loadRekordboxXML(source)
    // "REKORDBOX.XML" e "rekordbox.xml" são o mesmo arquivo no disco do Mac.
    let shouting = library.folder.appendingPathComponent("REKORDBOX.XML")
    #expect(model.writeRekordboxXML(to: shouting) == false)
    #expect(try Data(contentsOf: source) == before)

    // "Substituir" é uma escolha para aquela vez: a janela sempre abre com ela desligada.
    model.exportSettings.rekordbox.replaceExistingCues = true
    model.showRekordboxSheet = false
    model.openRekordboxSheet()
    #expect(model.exportSettings.rekordbox.replaceExistingCues == false)
    #expect(model.settings.exportSettings.rekordbox.replaceExistingCues == false)
}
