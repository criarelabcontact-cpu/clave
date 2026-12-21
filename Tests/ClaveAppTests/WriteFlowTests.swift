import ClaveEngine
import ClaveLibrary
import ClaveTags
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

@MainActor
@Test func writeAsksBeforeTouchingFiles() async throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"], settled: false)
    let model = library.model
    let url = try library.url(0)
    let before = try Fixtures.sha(url)

    model.requestWrite([library.ids[0]])
    #expect(model.pendingWriteRequest == [library.ids[0]])
    #expect(try Fixtures.sha(url) == before)

    await model.confirmWrite()
    #expect(model.pendingWriteRequest == nil)
    #expect(!model.isWriting)
    #expect(try TagFile.read(url: url).comment == "6A - Energy 6")
    #expect(try library.track(0).pendingWrite == false)
    #expect(try library.track(0).comment == "6A - Energy 6")
    #expect(try library.track(1).pendingWrite == true)
    #expect(model.statusMessage == "1 arquivo gravado.")
    #expect(model.writeReport == nil)
}

@MainActor
@Test func cancellingTheRequestTouchesNothing() async throws {
    let library = try TestLibrary(titles: ["Uma"], settled: false)
    let model = library.model
    let before = try Fixtures.sha(try library.url(0))
    model.requestWrite([library.ids[0]])
    model.cancelWriteRequest()
    await model.confirmWrite()
    #expect(model.pendingWriteRequest == nil)
    #expect(try Fixtures.sha(try library.url(0)) == before)
    #expect(try library.track(0).pendingWrite == true)
}

@MainActor
@Test func writeAllPendingAndReportFailures() async throws {
    let library = try TestLibrary(titles: ["Uma", "Sumiu"], settled: false)
    let model = library.model
    try FileManager.default.removeItem(at: try library.url(1))

    model.requestWriteAllPending()
    #expect(model.pendingWriteRequest == library.ids)
    await model.confirmWrite()

    #expect(model.statusMessage == "1 arquivo gravado · 1 não foi gravado.")
    #expect(model.writeReport?.map(\.title) == ["Sumiu"])
    #expect(model.writeReport?.first?.result == .failed("Arquivo não encontrado."))
    #expect(model.counts.pendingWrite == 1)
}

@MainActor
@Test func nothingPendingSaysSo() throws {
    let library = try TestLibrary(titles: ["Uma"])
    library.model.requestWriteAllPending()
    #expect(library.model.pendingWriteRequest == nil)
    #expect(library.model.statusMessage == "Não há nada a gravar: os arquivos estão em dia.")
    library.model.requestWrite([])
    #expect(library.model.pendingWriteRequest == nil)
}

@MainActor
@Test func cleanupProposalsApplyOnlyAccepted() throws {
    let library = try TestLibrary(titles: ["01 - Suja [www.site.com]", "02. Outra", "Limpa"])
    let model = library.model
    model.proposeCleanup(Set(library.ids))
    let proposals = try #require(model.cleanupProposals)
    // As sugestões seguem a ordem da tabela; o teste escolhe pela faixa, não pela posição.
    #expect(Set(proposals.map(\.after)) == ["Suja", "Outra"])
    let first = try #require(proposals.first { $0.trackID == library.ids[0] })

    model.applyCleanup([first.id])
    #expect(model.cleanupProposals == nil)
    #expect(try library.track(0).title == "Suja")
    #expect(try library.track(0).pendingWrite == true)
    #expect(try library.track(1).title == "02. Outra")
    #expect(try library.track(1).pendingWrite == false)
}

@MainActor
@Test func nothingToCleanSaysSo() throws {
    let library = try TestLibrary(titles: ["Limpa"])
    library.model.proposeCleanup(Set(library.ids))
    #expect(library.model.cleanupProposals == nil)
    #expect(library.model.statusMessage == "Não achei nada para limpar nas faixas selecionadas.")
}

@MainActor
@Test func writeSettingsAreSavedAndUsed() async throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"])
    let model = library.model
    #expect(model.counts.pendingWrite == 0)

    model.writeSettings.position = .beforeTitle
    #expect(model.settings.writeSettings.position == .beforeTitle)
    // Mudou o jeito de gravar: os arquivos deixam de estar em dia.
    #expect(model.counts.pendingWrite == 2)

    model.requestWriteAllPending()
    await model.confirmWrite()
    #expect(try TagFile.read(url: try library.url(0)).title == "6A - Energy 6 - Uma")
    #expect(try library.track(0).title == "6A - Energy 6 - Uma")
    #expect(model.counts.pendingWrite == 0)
    #expect(model.statusMessage == "2 arquivos gravados.")
}

@MainActor
@Test func changingNotationMarksFilesOutOfDate() throws {
    let library = try TestLibrary(titles: ["Uma"])
    library.model.keyDisplay = .name
    #expect(library.model.counts.pendingWrite == 1)
}

@MainActor
@Test func writingRefreshesTheCoverInTheTable() async throws {
    let library = try TestLibrary(titles: ["Uma"])
    let model = library.model
    #expect(model.artwork(for: library.ids[0]) == nil)
    model.writeSettings.coverStyle = .dark
    model.requestWriteAllPending()
    await model.confirmWrite()
    #expect(model.artwork(for: library.ids[0]) != nil)
    #expect(try TagFile.read(url: try library.url(0)).coverMark == "dark|6A|6")
}

@MainActor
@Test func confirmationTextSaysWhatWillBeWritten() throws {
    let library = try TestLibrary(titles: ["Uma"])
    let text = WriteWording.summary(WriteSettings(), display: .code)
    #expect(text == "o texto \u{201C}6A - Energy 6\u{201D} antes do comentário, o campo de tom e o campo de BPM")
    var other = WriteSettings()
    other.content = .key
    other.position = .afterTitle
    other.writeKeyField = false
    other.writeBpmField = false
    other.energyField = .beforeGrouping
    other.coverStyle = .light
    #expect(WriteWording.summary(other, display: .code)
        == "o texto \u{201C}6A\u{201D} depois do título, a energia antes do agrupamento e a capa com o tom")
    _ = library
}

@MainActor
@Test func theGravarButtonWritesEvenThoughTheAlertCloses() async throws {
    // Na tela, o aviso de confirmação fecha assim que o botão é apertado. Fechar o aviso não pode
    // desfazer o pedido que o botão acabou de confirmar.
    let library = try TestLibrary(titles: ["Uma"], settled: false)
    let model = library.model
    model.requestWrite([library.ids[0]])
    let task = model.startWrite()
    model.cancelWriteRequest()
    await task?.value
    #expect(try TagFile.read(url: try library.url(0)).comment == "6A - Energy 6")
    #expect(try library.track(0).pendingWrite == false)
    #expect(model.startWrite() == nil)
}

@MainActor
@Test func commentThatIsOnlyASiteIsCleaned() throws {
    #expect(TagCleaner.cleanComment("ClapCrate.me") == "")
    #expect(TagCleaner.cleanComment("www.mediahuman.com") == "")
    // Depois de gravado, o site fica atrás do carimbo do Clave: sai só o site.
    #expect(TagCleaner.cleanComment("6A - Energy 8 - ClapCrate.me") == "6A - Energy 8")
    #expect(TagCleaner.cleanComment("ClapCrate.me - boa para abrir") == "boa para abrir")
    #expect(TagCleaner.cleanComment("6A - Energy 6") == "6A - Energy 6")
    #expect(TagCleaner.cleanComment("Tocar no fim. Vol.2") == "Tocar no fim. Vol.2")
    #expect(TagCleaner.cleanText("will.i.am") == "will.i.am")
}


@MainActor
@Test func editsWaitWhileFilesAreBeingWritten() async throws {
    // Uma edição feita enquanto a faixa é gravada sairia da lista "a gravar" sem ir para o arquivo.
    let library = try TestLibrary(titles: ["Uma"], settled: false)
    let model = library.model
    model.selection = [library.ids[0]]
    model.requestWrite([library.ids[0]])
    let task = model.startWrite()
    var edit = TrackEdit()
    edit.title = "No meio"
    model.applyEdit(edit)
    #expect(model.statusMessage == "Espere a gravação terminar para editar.")
    await task?.value
    #expect(try library.track(0).title == "Uma")
    #expect(try library.track(0).pendingWrite == false)
    model.applyEdit(edit)
    #expect(try library.track(0).title == "No meio")
    #expect(try library.track(0).pendingWrite == true)
}

@MainActor
@Test func quittingWaitsForTheTrackBeingWritten() async throws {
    let library = try TestLibrary(titles: ["Uma", "Duas", "Três"], settled: false)
    let model = library.model
    var called = false
    // Nada sendo gravado: o app pode fechar na hora.
    #expect(model.finishWritingBeforeQuit { called = true } == false)
    #expect(!called)

    model.requestWriteAllPending()
    let task = model.startWrite()
    #expect(model.finishWritingBeforeQuit { called = true } == true)
    #expect(!called)
    await task?.value
    #expect(called)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { $0.contains(".clave-") }
    #expect(leftovers.isEmpty)
}
