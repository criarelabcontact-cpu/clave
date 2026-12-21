import ClaveEngine
import ClaveTags
import Foundation
import Testing
@testable import ClaveLibrary

private let noCover: TagPlanner.Cover = { _ in nil }
private let fakeCover: TagPlanner.Cover = { original in Data([0xAA]) + (original ?? Data()) }

private func track(key: String? = "6A", bpm: Double? = 124.4, energy: Int? = 6, title: String = "Nome") throws -> Track {
    let store = try makeStore()
    var track = try addTrack(store, title, analysis: sampleAnalysis(bpm: bpm, key: key, energy: energy))
    track.manualFields = []
    return track
}

private func settings(_ content: WriteContent = .keyEnergy, _ position: WritePosition = .beforeComment) -> WriteSettings {
    var settings = WriteSettings()
    settings.content = content
    settings.position = position
    return settings
}

/// Como o arquivo fica depois de gravar as mudanças.
private func applied(_ changes: TagChanges, to tags: TagData) -> TagData {
    var out = tags
    out.title = changes.title ?? out.title
    out.artist = changes.artist ?? out.artist
    out.album = changes.album ?? out.album
    out.genre = changes.genre ?? out.genre
    out.comment = changes.comment ?? out.comment
    out.grouping = changes.grouping ?? out.grouping
    out.label = changes.label ?? out.label
    out.key = changes.key ?? out.key
    out.bpm = changes.bpm ?? out.bpm
    out.coverMark = changes.coverMark ?? out.coverMark
    switch changes.artwork {
    case .keep: break
    case .set(let image): out.artwork = image
    case .remove: out.artwork = nil
    }
    switch changes.backupArtwork {
    case .keep: break
    case .set(let image): out.backupArtwork = image
    case .remove: out.backupArtwork = nil
    }
    return out
}

private func plan(_ track: Track, _ current: TagData, _ settings: WriteSettings = WriteSettings(),
                  display: KeyDisplay = .code, previous: String? = nil, at position: WritePosition? = nil,
                  cover: TagPlanner.Cover = noCover) -> TagChanges {
    TagPlanner.changes(for: track, current: current, settings: settings, display: display,
                       previousStamp: previous, previousPosition: position, cover: cover)
}

@Test func defaultWritesCommentKeyAndBpm() throws {
    let changes = plan(try track(), TagData())
    var expected = TagChanges()
    expected.comment = "6A - Energy 6"
    expected.key = "6A"
    expected.bpm = "124"
    #expect(changes == expected)
    #expect(WriteSettings() == settings(.keyEnergy, .beforeComment))
}

@Test func everyContentAndPosition() throws {
    let track = try track()
    let stamps: [WriteContent: String] = [.key: "6A", .energy: "Energy 6", .keyEnergy: "6A - Energy 6", .keyBpmEnergy: "6A - 124 - Energy 6"]
    var file = TagData()
    file.title = "Nome"
    file.artist = "Artista"
    file.comment = "velho"
    for content in WriteContent.allCases {
        let stamp = try #require(stamps[content])
        #expect(TagPlanner.stamp(key: track.key, bpm: track.bpm, energy: track.energy, settings: settings(content), display: .code) == stamp)
        for position in WritePosition.allCases {
            let changes = plan(track, file, settings(content, position))
            switch position {
            case .beforeArtist: #expect(changes.artist == "\(stamp) - Artista")
            case .beforeTitle: #expect(changes.title == "\(stamp) - Nome")
            case .afterTitle: #expect(changes.title == "Nome - \(stamp)")
            case .beforeComment: #expect(changes.comment == "\(stamp) - velho")
            case .replaceComment: #expect(changes.comment == stamp)
            }
            let touched = [changes.title, changes.artist, changes.comment].compactMap { $0 }.count
            #expect(touched == 1)
        }
    }
}

@Test func leadingZeroAndNotations() throws {
    let key = MusicalKey(code: "6A")!
    #expect(TagPlanner.keyText(key, display: .code, leadingZero: false) == "6A")
    #expect(TagPlanner.keyText(key, display: .code, leadingZero: true) == "06A")
    #expect(TagPlanner.keyText(key, display: .name, leadingZero: true) == key.name)
    #expect(TagPlanner.keyText(key, display: .both, leadingZero: false) == "6A/\(key.name)")
    #expect(TagPlanner.keyText(MusicalKey(code: "11B")!, display: .code, leadingZero: true) == "11B")
    #expect(TagPlanner.bpmText(124.4) == "124")
    #expect(TagPlanner.bpmText(127.5) == "128")

    var zero = WriteSettings()
    zero.leadingZero = true
    let changes = plan(try track(), TagData(), zero)
    #expect(changes.comment == "06A - Energy 6")
    #expect(changes.key == "06A")

    // No campo próprio de tom vai o código, ou o nome quando a notação é "nome musical".
    #expect(plan(try track(), TagData(), display: .both).key == "6A")
    #expect(plan(try track(), TagData(), display: .both).comment == "6A/\(key.name) - Energy 6")
    #expect(plan(try track(), TagData(), display: .name).key == key.name)
}

@Test func writingTwiceChangesNothing() throws {
    var file = TagData()
    file.title = "Nome"
    file.artist = "Artista"
    file.comment = "comentário do dono"
    file.grouping = "Grupo"
    file.label = "Selo"
    file.artwork = Data([1, 2, 3])
    for display in [KeyDisplay.code, .name, .both] {
        for content in WriteContent.allCases {
            for position in WritePosition.allCases {
                for energyField in EnergyField.allCases {
                    var options = settings(content, position)
                    options.energyField = energyField
                    options.coverStyle = .dark
                    var track = try track()
                    let stamp = TagPlanner.stamp(key: track.key, bpm: track.bpm, energy: track.energy, settings: options, display: display)
                    let first = plan(track, file, options, display: display, cover: fakeCover)
                    #expect(!first.isEmpty)
                    let written = applied(first, to: file)
                    // Depois de gravar, o banco espelha o arquivo.
                    track.title = written.title
                    track.artist = written.artist
                    track.comment = written.comment
                    let second = plan(track, written, options, display: display, previous: stamp, at: position, cover: fakeCover)
                    #expect(second.isEmpty, "\(display) \(content) \(position) \(energyField): \(second)")
                }
            }
        }
    }
}

@Test func changingPositionMovesTheStamp() throws {
    var file = TagData()
    file.title = "Nome"
    file.comment = "meu comentário"
    var track = try track()
    let first = plan(track, file, settings(.keyEnergy, .beforeTitle))
    let written = applied(first, to: file)
    #expect(written.title == "6A - Energy 6 - Nome")
    track.title = written.title

    let second = plan(track, written, settings(.keyEnergy, .beforeComment), previous: "6A - Energy 6", at: .beforeTitle)
    #expect(second.title == "Nome")
    #expect(second.comment == "6A - Energy 6 - meu comentário")

    // Mesmo sem o Clave lembrar do carimbo antigo (banco novo), ele é reconhecido e trocado.
    track.energy = 8
    let third = plan(track, written, settings(.keyBpmEnergy, .afterTitle))
    #expect(third.title == "Nome - 6A - 124 - Energy 8")
}

@Test func oldCommentIsKeptAfterTheStamp() throws {
    var file = TagData()
    file.comment = "meu comentário"
    #expect(plan(try track(), file).comment == "6A - Energy 6 - meu comentário")
    #expect(plan(try track(), file, settings(.keyEnergy, .replaceComment)).comment == "6A - Energy 6")
}

@Test func noteNamesInTitlesAreNotStripped() {
    func strip(_ text: String, _ previous: String? = nil) -> String { TagPlanner.strip(text, previousStamp: previous) }
    #expect(strip("A - Minha Música") == "A - Minha Música")
    #expect(strip("Am - Nome") == "Am - Nome")
    #expect(strip("13A - Nome") == "13A - Nome")
    #expect(strip("99 Problems") == "99 Problems")
    #expect(strip("Gm - Nome", "Gm") == "Nome")
    #expect(strip("Nome - Gm", "Gm") == "Nome")
    #expect(strip("Gm - Energy 6 - Nome") == "Nome")
    #expect(strip("6A - Energy 6 - Nome") == "Nome")
    #expect(strip("06A - 124 - Energy 10 - Nome") == "Nome")
    #expect(strip("6A/Gm - Energy 6 - Nome") == "Nome")
    #expect(strip("Nome - 6A - Energy 6") == "Nome")
    #expect(strip("Energy 7 - Nome") == "Nome")
    #expect(strip("12B - Nome") == "Nome")
    #expect(strip("6A") == "")
    #expect(strip("6A - Energy 6") == "")
    #expect(strip("  Nome  ") == "Nome")
}

@Test func handEditedTextGoesToFile() throws {
    var file = TagData()
    file.title = "Velho"
    file.album = "Disco velho"
    var track = try track()
    track.title = "Novo"
    track.album = "Disco novo"
    track.genre = "House"
    track.manualFields = [.title, .album, .genre]
    let changes = plan(track, file)
    #expect(changes.title == "Novo")
    #expect(changes.album == "Disco novo")
    #expect(changes.genre == "House")
    #expect(changes.comment == "6A - Energy 6")
}

@Test func untouchedTextStaysOut() throws {
    var file = TagData()
    file.title = "No arquivo"
    file.album = "Disco do arquivo"
    file.genre = "Techno"
    var track = try track()
    track.title = "Na tabela"
    track.album = "Outro"
    track.genre = "House"
    let changes = plan(track, file)
    #expect(changes.title == nil)
    #expect(changes.album == nil)
    #expect(changes.genre == nil)
    #expect(changes.artist == nil)
}

@Test func fileWithoutTitleUsesTheShownName() throws {
    let track = try track(title: "nome-do-arquivo")
    #expect(plan(track, TagData(), settings(.keyEnergy, .beforeTitle)).title == "6A - Energy 6 - nome-do-arquivo")
    #expect(plan(track, TagData(), settings(.keyEnergy, .beforeComment)).title == nil)
}

@Test func emptyFileFieldFallsBackToWhatTheTableShows() throws {
    // MP3 que só tem a tag antiga: o leitor do Clave vê o arquivo sem artista, mas a tabela mostra.
    var track = try track()
    track.artist = "Fulano"
    track.comment = "anotação antiga"
    #expect(plan(track, TagData(), settings(.keyEnergy, .beforeArtist)).artist == "6A - Energy 6 - Fulano")
    // O comentário não entra nessa regra: o que o sistema chama de comentário pode ser dado técnico
    // (os números de volume do iTunes), e isso não pode ir parar no comentário do arquivo.
    #expect(plan(track, TagData(), settings(.keyEnergy, .beforeComment)).comment == "6A - Energy 6")
    #expect(plan(track, TagData(), settings(.keyEnergy, .beforeComment)).artist == nil)
}

@Test func energyBeforeGroupingAndInLabel() throws {
    var file = TagData()
    file.grouping = "Grupo"
    file.label = "Selo"
    var options = WriteSettings()
    options.energyField = .beforeGrouping
    let first = plan(try track(), file, options)
    #expect(first.grouping == "Energy 6 - Grupo")
    #expect(first.label == nil)

    // Trocar para "no lugar da gravadora" tira a energia do agrupamento.
    let written = applied(first, to: file)
    options.energyField = .replaceLabel
    let second = plan(try track(), written, options)
    #expect(second.grouping == "Grupo")
    #expect(second.label == "Energy 6")

    // Desligar tira o que o Clave pôs.
    options.energyField = .none
    let third = plan(try track(), applied(second, to: written), options)
    #expect(third.label == "")
    #expect(third.grouping == nil)
}

@Test func trackWithoutKeyWritesWhatItHas() throws {
    let noKey = try track(key: nil)
    let changes = plan(noKey, TagData())
    #expect(changes.comment == "Energy 6")
    #expect(changes.key == nil)
    #expect(changes.bpm == "124")
    #expect(plan(try track(key: nil, bpm: nil, energy: nil), TagData()).isEmpty)
}

@Test func keyAndBpmFieldsCanBeTurnedOff() throws {
    var options = WriteSettings()
    options.writeKeyField = false
    options.writeBpmField = false
    let changes = plan(try track(), TagData(), options)
    #expect(changes.key == nil)
    #expect(changes.bpm == nil)
    #expect(changes.comment == "6A - Energy 6")
}

@Test func sameBpmWithDecimalsIsNotRewritten() throws {
    var file = TagData()
    file.bpm = "124.00"
    file.key = "6A"
    file.comment = "6A - Energy 6"
    #expect(plan(try track(), file).isEmpty)
}

@Test func coverStyleStoresBackupAndMark() throws {
    var file = TagData()
    file.artwork = Data([1, 2, 3])
    var options = WriteSettings()
    options.coverStyle = .dark
    let changes = plan(try track(), file, options, cover: fakeCover)
    #expect(changes.artwork == .set(Data([0xAA, 1, 2, 3])))
    #expect(changes.backupArtwork == .set(Data([1, 2, 3])))
    #expect(changes.coverMark == "dark|6A|6")

    // Mudou a energia: a capa é refeita a partir da original guardada, e a cópia não é trocada.
    let written = applied(changes, to: file)
    var louder = try track()
    louder.energy = 9
    let again = plan(louder, written, options, cover: fakeCover)
    #expect(again.artwork == .set(Data([0xAA, 1, 2, 3])))
    #expect(again.backupArtwork == .keep)
    #expect(again.coverMark == "dark|6A|9")
}

@Test func backToOriginalRestoresCover() throws {
    var file = TagData()
    file.artwork = Data([0xAA, 1, 2, 3])
    file.backupArtwork = Data([1, 2, 3])
    file.coverMark = "dark|6A|6"
    file.comment = "6A - Energy 6"
    file.key = "6A"
    file.bpm = "124"
    let changes = plan(try track(), file)
    #expect(changes.artwork == .set(Data([1, 2, 3])))
    #expect(changes.backupArtwork == .remove)
    #expect(changes.coverMark == "")
    #expect(plan(try track(), applied(changes, to: file)).isEmpty)
}

@Test func coverWithoutOriginal() throws {
    var options = WriteSettings()
    options.coverStyle = .light
    let changes = plan(try track(), TagData(), options, cover: fakeCover)
    #expect(changes.artwork == .set(Data([0xAA])))
    #expect(changes.backupArtwork == .keep)
    #expect(changes.coverMark == "light|6A|6")

    let written = applied(changes, to: TagData())
    let back = plan(try track(), written)
    #expect(back.artwork == .remove)
    #expect(back.coverMark == "")
    // Sem tom não há o que desenhar.
    #expect(plan(try track(key: nil), TagData(), options, cover: fakeCover).artwork == .keep)
}

@Test func writeSettingsPersist() throws {
    let db = try Database.inMemory()
    let store = SettingsStore(db: db)
    #expect(store.writeSettings == WriteSettings())
    var changed = WriteSettings()
    changed.content = .keyBpmEnergy
    changed.position = .afterTitle
    changed.writeBpmField = false
    changed.energyField = .replaceLabel
    changed.leadingZero = true
    changed.coverStyle = .keyEnergy
    store.writeSettings = changed
    #expect(SettingsStore(db: db).writeSettings == changed)
}


@Test func noteOnlyStampDoesNotPileUpWhenTheMemoryIsLost() throws {
    // Notação "nome musical" e "só o tom": o carimbo é só "Gm", que não dá para reconhecer sozinho.
    // Se o Clave não lembra do que gravou (arquivo reimportado), a pista é o campo de tom do arquivo.
    var file = TagData()
    file.comment = "comentário do dono"
    let track = try track()
    let name = MusicalKey(code: "6A")!.name
    let options = settings(.key, .beforeComment)
    let first = plan(track, file, options, display: .name)
    #expect(first.comment == "\(name) - comentário do dono")
    let written = applied(first, to: file)
    #expect(plan(track, written, options, display: .name).isEmpty)
}

@Test func previousStampIsOnlyRemovedWhereItWasWritten() throws {
    // Tom Lá maior, carimbo "A" no comentário. Um título que começa com "A - " não é carimbo.
    var file = TagData()
    file.title = "A - Minha Música"
    file.comment = "A"
    file.key = "A"
    file.bpm = "124"
    let track = try track(key: "11B")
    #expect(MusicalKey(code: "11B")!.name == "A")
    let changes = plan(track, file, settings(.key, .beforeComment), display: .name, previous: "A", at: .beforeComment)
    #expect(changes.title == nil)
    #expect(changes.isEmpty)
}
