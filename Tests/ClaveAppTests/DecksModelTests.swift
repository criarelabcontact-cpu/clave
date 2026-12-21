import ClaveEngine
import ClaveLibrary
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

@MainActor
struct DecksModelTests {
    typealias Spec = DeckLibrary.Spec

    /// Âncora em 12A a 124 BPM e três parceiras: mesmo tom, vizinha, e uma que precisa subir um semitom.
    static func library() throws -> DeckLibrary {
        try DeckLibrary([
            Spec(title: "Âncora", key: "12A", bpm: 124, cues: [0, 8, 16]),
            Spec(title: "Mesmo tom", key: "12A", bpm: 124, cues: [0, 4]),
            Spec(title: "Vizinha", key: "11A", bpm: 128, cues: [2]),
            Spec(title: "Sobe um", key: "5A", bpm: 120),
            Spec(title: "Outro mundo", key: "9B", bpm: 90),
        ])
    }

    /// Quanto as batidas do deck B estão fora das do deck A, em frações de batida mestre (0 = juntas).
    static func beatOffset(_ decks: DecksModel) throws -> Double {
        let a = try #require(decks.state(.a).tempo), b = try #require(decks.state(.b).tempo)
        let beatsA = (decks.engine.inputTime(.a) - a.firstBeat) / a.beatInterval
        let beatsB = (decks.engine.inputTime(.b) - b.firstBeat) / b.beatInterval
        // Cada deck anda `taxa × BPM / 60` batidas por segundo de som: com os andamentos casados, a diferença é fixa.
        let difference = beatsB - beatsA
        return abs(difference - difference.rounded())
    }

    @Test func doubleClickLoadsAnchorAndFirstPartner() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        #expect(decks.state(.a).track?.title == "Âncora")
        #expect(decks.state(.a).cues.map(\.time) == [0, 8, 16])
        #expect(decks.state(.a).tempo?.bpm == 124)
        #expect(!decks.state(.a).isLoading)
        #expect(decks.engine.duration(.a) == 30)
        // A primeira ideia (mesmo tom, mesmo BPM) entra sozinha no deck B.
        #expect(decks.ideas.map(\.track.title) == ["Mesmo tom", "Vizinha", "Sobe um"])
        #expect(decks.state(.b).track?.title == "Mesmo tom")
        #expect(decks.engine.duration(.b) == 30)
        #expect(decks.ideaCounterText == "1 / 3")
        #expect(decks.masterBPM == 124)
        #expect(!decks.isTesting)
        #expect(decks.keyText(.a) == "12A")
        #expect(decks.bpmText(.a) == "124 BPM")
    }

    @Test func nextAndPreviousWalkTheIdeas() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Vizinha")
        #expect(decks.ideaCounterText == "2 / 3")
        decks.nextIdea()
        decks.nextIdea()                       // dá a volta
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Mesmo tom")
        #expect(decks.ideaCounterText == "1 / 3")
        decks.previousIdea()                   // e volta pelo outro lado
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Sobe um")
        #expect(decks.ideaCounterText == "3 / 3")
        #expect(decks.engine.duration(.b) == 30)
    }

    @Test func partnerPlaysTransposedAndAtTheAnchorTempo() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.previousIdea()                   // "Sobe um": 5A a 120 BPM
        await decks.settle()
        #expect(decks.state(.b).semitones == 1)
        #expect(decks.keyText(.b) == "5A → 12A, +1 semitom")
        #expect(decks.bpmText(.b) == "120 → 124 BPM")
        #expect(abs(decks.engine.rate(.b) - 124.0 / 120) < 1e-9)
        #expect(decks.engine.rate(.a) == 1)
        decks.nextIdea()                       // "Mesmo tom": nada a mudar
        await decks.settle()
        #expect(decks.state(.b).semitones == 0)
        #expect(decks.keyText(.b) == "12A")
        #expect(decks.bpmText(.b) == "124 BPM")
    }

    @Test func testStartsBothDecksAlignedAndStopPausesThem() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha", 128 BPM
        await decks.settle()
        decks.toggleTest()
        #expect(decks.isTesting)
        // Dez segundos de som: as batidas dos dois decks saem juntas (nenhuma batida dobrada).
        #expect(try library.doubledBeats(10, master: 124) == 0)
        #expect(decks.engine.isPlaying(.a) && decks.engine.isPlaying(.b))
        #expect(try Self.beatOffset(decks) < 0.01)
        decks.toggleTest()
        try library.play(0.2)
        #expect(!decks.isTesting)
        #expect(!decks.engine.isPlaying(.a) && !decks.engine.isPlaying(.b))
    }

    @Test func testEndsByItselfWhenBothTracksEnd() async throws {
        let library = try DeckLibrary([
            Spec(title: "Curta", key: "12A", bpm: 124, seconds: 3),
            Spec(title: "Curta também", key: "12A", bpm: 124, seconds: 3),
        ])
        await library.load(0)
        library.decks.toggleTest()
        #expect(library.decks.isTesting)
        try library.play(4)
        #expect(!library.decks.isTesting)
    }

    @Test func clickingACueDuringAMashupTestMovesBothDecks() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha", 128 BPM
        await decks.settle()
        decks.toggleTest()
        try library.play(3)
        // Cue 3 do deck A, em 16 s.
        let cue = try #require(decks.state(.a).cues.last)
        decks.clickCue(.a, id: cue.id)
        try library.play(0.05)
        #expect(abs(decks.engine.inputTime(.a) - 16) < 0.1)
        // A parceira foi para o ponto que soa junto: 16 s da âncora = batida 33,07 → mesma batida dela.
        #expect(try Self.beatOffset(decks) < 0.01)
        #expect(abs(decks.engine.inputTime(.b) - 16 * 124.0 / 128 * (128.0 / 124) * (124.0 / 128)) < 0.6)
        #expect(decks.state(.a).selectedCueID == cue.id)
        #expect(try library.doubledBeats(8, master: 124) == 0)
        // E o cue de um deck B também leva os dois.
        let cueB = try #require(decks.state(.b).cues.first)
        decks.clickCue(.b, id: cueB.id)
        try library.play(0.05)
        #expect(abs(decks.engine.inputTime(.b) - 2) < 0.1)
        #expect(try Self.beatOffset(decks) < 0.01)
    }

    @Test func clickingTheWaveMovesOneDeckOnTheGrid() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha", 128 BPM
        await decks.settle()
        decks.toggleTest()
        try library.play(3)
        let before = decks.engine.inputTime(.a)
        decks.clickWave(.b, at: 12.3)
        try library.play(0.05)
        // Só o deck B mudou de lugar, e parou perto do ponto clicado, em cima da batida.
        #expect(abs(decks.engine.inputTime(.a) - before) < 0.1)
        #expect(abs(decks.engine.inputTime(.b) - 12.3) < 0.4)
        #expect(try Self.beatOffset(decks) < 0.01)
        #expect(try library.doubledBeats(8, master: 124) == 0)
        // Fora do teste, clicar na onda toca aquele deck a partir dali.
        decks.stop()
        try library.play(0.2)
        decks.clickWave(.a, at: 5)
        try library.play(0.5)
        #expect(decks.engine.isPlaying(.a))
        #expect(!decks.engine.isPlaying(.b))
        #expect(abs(decks.engine.inputTime(.a) - 5.5) < 0.05)
        #expect(!decks.isTesting)
    }

    @Test func trackWithoutGridPlaysUnmatchedAndSaysSo() async throws {
        let library = try DeckLibrary([
            Spec(title: "Âncora", key: "12A", bpm: 124),
            Spec(title: "Sem grade", key: "12A", bpm: nil),
        ])
        await library.load(0)
        let decks = library.decks
        // Sem BPM a faixa não entra nas ideias; o dono a põe no deck B pela lista de mashups ou pelo par.
        #expect(decks.ideas.isEmpty)
        #expect(decks.ideaCounterText == "0 / 0")
        decks.load(trackID: library.ids[1], on: .b)
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Sem grade")
        #expect(decks.bpmText(.b) == "— BPM")
        decks.toggleTest()
        try library.play(1)
        #expect(decks.isTesting)
        #expect(decks.engine.isPlaying(.a) && decks.engine.isPlaying(.b))
        #expect(decks.engine.rate(.b) == 1)
        #expect(decks.notice == "Sem grade de batidas em uma das faixas: as duas tocam sem casar.")
        // Loop também precisa da grade.
        decks.setLoop(4, for: .b)
        #expect(decks.loopBeats(.b) == nil)
        #expect(decks.notice == "Esta faixa não tem grade de batidas para o loop.")
        // E clicar num cue ou na onda não trava nada.
        decks.clickWave(.b, at: 5)
        try library.play(0.2)
        #expect(abs(decks.engine.inputTime(.b) - 5.2) < 0.1)
    }

    @Test func missingFileShowsAMessageAndKeepsTheOtherDeck() async throws {
        let library = try DeckLibrary([
            Spec(title: "Âncora", key: "12A", bpm: 124),
            Spec(title: "Sumida", key: "12A", bpm: 124, missing: true),
            Spec(title: "Presente", key: "11A", bpm: 124),
        ])
        await library.load(0)
        let decks = library.decks
        // A faixa cujo arquivo sumiu nem entra nas ideias.
        #expect(decks.ideas.map(\.track.title) == ["Presente"])
        decks.load(trackID: library.ids[1], on: .b)
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Sumida")
        #expect(decks.state(.b).message == "Arquivo não encontrado.")
        #expect(decks.engine.duration(.b) == 0)
        #expect(decks.engine.duration(.a) == 30)
        decks.toggleTest()
        #expect(!decks.isTesting)
        #expect(decks.notice == "Não há som no deck B para testar.")
        // Um arquivo que não é áudio dá outra frase.
        try Data("lixo".utf8).write(to: library.folder.appendingPathComponent("deck-1.wav"))
        decks.load(trackID: library.ids[1], on: .b)
        await decks.settle()
        #expect(decks.state(.b).message == "Não consegui abrir este arquivo de áudio.")
        // A âncora sumida também só avisa.
        try FileManager.default.removeItem(at: library.folder.appendingPathComponent("deck-0.wav"))
        await library.load(0)
        #expect(decks.state(.a).message == "Arquivo não encontrado.")
        decks.toggleTest()
        #expect(decks.notice == "Não há som no deck A para testar.")
    }

    @Test func changingTheAnchorKeyRedoesTheIdeas() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        #expect(decks.state(.b).track?.title == "Mesmo tom")
        // Âncora um semitom abaixo: 12A → 5A. Quem combina sem mexer agora é "Sobe um".
        decks.setSemitones(-1, for: .a)
        await decks.settle()
        #expect(decks.state(.a).semitones == -1)
        #expect(decks.keyText(.a) == "12A → 5A, −1 semitom")
        #expect(decks.ideas.first?.track.title == "Sobe um")
        // A parceira que estava no deck continua lá, porque ainda está na lista (agora transposta).
        #expect(decks.state(.b).track?.title == "Mesmo tom")
        #expect(decks.state(.b).semitones == -1)
        #expect(decks.ideaCounterText == "2 / 3")
        // Fora de −6…+6 não vale.
        decks.setSemitones(9, for: .a)
        #expect(decks.state(.a).semitones == -1)
        // No deck B, a transposição é do dono e não mexe nas ideias.
        decks.setSemitones(2, for: .b)
        #expect(decks.state(.b).semitones == 2)
        #expect(decks.ideaCounterText == "2 / 3")
    }

    @Test func masterBPMChangesBothRates() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha", 128 BPM
        await decks.settle()
        decks.setMasterBPM(126)
        #expect(decks.masterBPM == 126)
        #expect(abs(decks.engine.rate(.a) - 126.0 / 124) < 1e-9)
        #expect(abs(decks.engine.rate(.b) - 126.0 / 128) < 1e-9)
        #expect(decks.bpmText(.a) == "124 → 126 BPM")
        #expect(decks.bpmText(.b) == "128 → 126 BPM")
        // Mudar com as duas tocando mantém as batidas juntas.
        decks.toggleTest()
        try library.play(3)
        decks.setMasterBPM(122)
        try library.play(2)
        #expect(try library.doubledBeats(8, master: 122) == 0)
        // Valores absurdos são ignorados; "nenhum" volta ao BPM do deck A.
        decks.setMasterBPM(900)
        #expect(decks.masterBPM == 122)
        decks.setMasterBPM(nil)
        #expect(decks.masterBPM == 124)
        #expect(decks.engine.rate(.a) == 1)
    }

    @Test func djMixStartsAtTheEndOfAAndTheStartOfB() async throws {
        let library = try DeckLibrary([
            Spec(title: "Saindo", key: "12A", bpm: 120, seconds: 40, cues: [0, 16, 28]),
            Spec(title: "Entrando", key: "11A", bpm: 125, seconds: 40, cues: [4.32, 20.16]),
            Spec(title: "Precisa transpor", key: "5A", bpm: 120),
        ])
        await library.load(0)
        let decks = library.decks
        decks.mode = .djMix
        await decks.settle()
        // No DJ mix só entram tons que já combinam.
        #expect(decks.ideas.map(\.track.title) == ["Entrando"])
        #expect(decks.state(.b).semitones == 0)
        decks.toggleTest()
        try library.play(0.05)
        // O último cue da faixa que sai com o primeiro cue da faixa que entra.
        #expect(abs(decks.engine.inputTime(.a) - 28) < 0.1)
        #expect(abs(decks.engine.inputTime(.b) - 4.32) < 0.1)
        #expect(try Self.beatOffset(decks) < 0.01)
        #expect(try library.doubledBeats(6, master: 120) == 0)
        // Voltar para Mashup traz de volta a ideia que precisa transpor.
        decks.mode = .mashup
        await decks.settle()
        #expect(!decks.isTesting)
        #expect(decks.ideas.count == 2)
    }

    @Test func saveMashupStoresThePairOnce() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.previousIdea()                   // "Sobe um", +1 semitom
        await decks.settle()
        #expect(decks.saveMashup())
        #expect(decks.notice == "Mashup salvo nos favoritos.")
        #expect(decks.saveMashup())
        let saved = try library.model.mashupStore.all()
        #expect(saved.count == 1)
        #expect(saved.first?.trackA.title == "Âncora")
        #expect(saved.first?.trackB.title == "Sobe um")
        #expect(saved.first?.shiftB == 1)
        #expect(saved.first?.masterBPM == 124)
        #expect(library.model.mashupCount == 1)
        // Abrir o par salvo põe as duas faixas de volta, com a transposição guardada.
        await library.load(4)                  // outra âncora qualquer
        decks.loadPair(try #require(saved.first))
        await decks.settle()
        #expect(decks.state(.a).track?.title == "Âncora")
        #expect(decks.state(.b).track?.title == "Sobe um")
        #expect(decks.state(.b).semitones == 1)
        #expect(decks.engine.duration(.a) == 30 && decks.engine.duration(.b) == 30)
        // Sem as duas faixas não há o que salvar.
        let empty = try DeckLibrary([Spec(title: "Só uma", key: "12A")])
        await empty.load(0)
        #expect(!empty.decks.saveMashup())
        #expect(empty.decks.notice == "Para salvar, é preciso uma faixa em cada deck.")
    }

    @Test func saveToPlaylistAddsBothInOrderAndMovesOn() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.mode = .djMix
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Mesmo tom")
        let playlist = try library.model.playlistStore.create(name: "Set de sábado", emoji: "🎧")
        #expect(decks.saveToPlaylist(playlist.id))
        await decks.settle()
        var filter = TrackFilter()
        filter.list = .playlist(playlist.id)
        #expect(try library.model.trackStore.tracks(filter, sort: .playlistPosition, ascending: true).map(\.title) == ["Âncora", "Mesmo tom"])
        // A faixa do deck B passou para o A, e veio uma ideia nova para o B.
        #expect(decks.state(.a).track?.title == "Mesmo tom")
        #expect(decks.state(.b).track?.title == "Vizinha")
        // Salvar de novo acrescenta só a faixa nova, depois das outras.
        #expect(decks.saveToPlaylist(playlist.id))
        await decks.settle()
        #expect(try library.model.trackStore.tracks(filter, sort: .playlistPosition, ascending: true).map(\.title) == ["Âncora", "Mesmo tom", "Vizinha"])
        // O que já está no set não volta como ideia: para "Vizinha" não sobrou próxima faixa.
        #expect(decks.state(.a).track?.title == "Vizinha")
        #expect(decks.state(.b).track == nil)
        #expect(!decks.saveToPlaylist(playlist.id))
        #expect(decks.notice == "Para salvar, é preciso uma faixa em cada deck.")
        #expect(decks.saveToNewPlaylist(name: "Outra", emoji: "") == nil)

        // Criar a playlist na hora, com as duas faixas.
        let fresh = try Self.library()
        await fresh.load(0)
        fresh.decks.mode = .djMix
        await fresh.decks.settle()
        #expect(fresh.decks.saveToNewPlaylist(name: "   ", emoji: "") == nil)
        #expect(fresh.decks.state(.a).track?.title == "Âncora")
        let created = try #require(fresh.decks.saveToNewPlaylist(name: "Novo set", emoji: "🔥"))
        await fresh.decks.settle()
        var newFilter = TrackFilter()
        newFilter.list = .playlist(created)
        #expect(try fresh.model.trackStore.tracks(newFilter, sort: .playlistPosition, ascending: true).map(\.title) == ["Âncora", "Mesmo tom"])
        // Playlist que não existe: avisa e não muda os decks.
        let before = fresh.decks.state(.a).track?.id
        #expect(!fresh.decks.saveToPlaylist(9_999))
        #expect(fresh.decks.state(.a).track?.id == before)
    }

    @Test func moveBToAKeepsPlayingMaterialAndBringsNewIdeas() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha", 128 BPM
        await decks.settle()
        decks.toggleTest()
        try library.play(2)
        let audio = try #require(decks.engine.audio(.b))
        let place = decks.engine.inputTime(.b)
        decks.moveBToA()
        await decks.settle()
        #expect(!decks.isTesting)
        #expect(decks.state(.a).track?.title == "Vizinha")
        #expect(decks.engine.audio(.a) === audio)          // o mesmo som, sem ler o arquivo de novo
        #expect(decks.state(.a).semitones == 0)
        #expect(decks.masterBPM == 128)
        #expect(decks.engine.rate(.a) == 1)
        // Continua de onde estava, tocando.
        try library.play(0.1)
        #expect(decks.engine.isPlaying(.a))
        #expect(abs(decks.engine.inputTime(.a) - place) < 0.4)
        // E o deck B já tem a primeira ideia para a faixa nova (11A: a âncora antiga, vizinha, serve).
        #expect(decks.state(.b).track?.title == "Âncora")
        #expect(decks.ideaCounterText.hasPrefix("1 / "))
        // Sem faixa no deck B, o botão não faz nada.
        let alone = try DeckLibrary([Spec(title: "Só uma", key: "12A")])
        await alone.load(0)
        alone.decks.moveBToA()
        #expect(alone.decks.state(.a).track?.title == "Só uma")
    }

    @Test func movingKeepsEachDecksOwnZoom() async throws {
        // Achado na tela: ao passar a faixa do deck B para o A, o zoom dos dois decks trocava de lado.
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.setZoom(4, for: .a)
        decks.setZoom(2, for: .b)
        decks.setZoom(3, for: .a)              // só 1, 2, 4 e 8 valem
        #expect(decks.state(.a).zoom == 4)
        decks.moveBToA()
        await decks.settle()
        #expect(decks.state(.a).zoom == 4)
        #expect(decks.state(.b).zoom == 2)
        // E trocar de ideia ou de âncora também não mexe no zoom.
        decks.nextIdea()
        await library.load(2)
        #expect(decks.state(.a).zoom == 4)
        #expect(decks.state(.b).zoom == 2)
    }

    @Test func cuesAddedOnADeckAreSavedAndSnapToTheGrid() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.clickWave(.a, at: 10.1)
        try library.play(1)
        decks.stop()
        try library.play(0.3)
        let heard = decks.engine.time(.a)
        decks.addCue(.a)
        await decks.settle()
        let cues = decks.state(.a).cues
        #expect(cues.count == 4)
        let added = try #require(cues.first { !$0.isAutomatic })
        // Gruda na batida mais próxima do ponto que se ouvia (124 BPM: uma batida a cada 0,484 s).
        let beat = 60.0 / 124
        #expect(abs(added.time - (heard / beat).rounded() * beat) < 1e-6)
        #expect(decks.state(.a).selectedCueID == added.id)
        #expect(cues.map(\.name) == ["Cue 1", "Cue 2", "Cue 3", "Cue 4"])
        #expect(try library.model.trackStore.cues(for: library.ids[0]).count == 4)
        #expect(library.model.tracks.first { $0.id == library.ids[0] }?.cueCount == 4)
        // Snap: o cue escolhido vem para o ponto em que o deck está.
        decks.clickWave(.a, at: 20.2)
        try library.play(0.5)
        decks.stop()
        try library.play(0.3)
        decks.selectCue(.a, id: added.id)
        decks.snapCue(.a)
        await decks.settle()
        let moved = try #require(decks.state(.a).cues.first { $0.id == added.id })
        #expect(abs(moved.time - (decks.engine.time(.a) / beat).rounded() * beat) < 1e-6)
        // Apagar.
        decks.deleteCue(.a, id: added.id)
        await decks.settle()
        #expect(decks.state(.a).cues.count == 3)
        #expect(try library.model.trackStore.cues(for: library.ids[0]).count == 3)
        // No máximo 8 cues.
        let full = try DeckLibrary([Spec(title: "Cheia", key: "12A", cues: [0, 2, 4, 6, 8, 10, 12, 14])])
        await full.load(0)
        full.decks.clickWave(.a, at: 20)
        full.decks.addCue(.a)
        #expect(full.decks.state(.a).cues.count == 8)
    }

    @Test func loopRepeatsWholeBeatsOnTheDeck() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha", 128 BPM
        await decks.settle()
        decks.toggleTest()
        try library.play(2)
        decks.setLoop(4, for: .a)
        #expect(decks.loopBeats(.a) == 4)
        let loop = try #require(decks.engine.loop(.a))
        #expect(abs((loop.upperBound - loop.lowerBound) - 4 * 60.0 / 124) < 1e-6)
        // O deck A fica dando voltas, o B segue, e as batidas continuam juntas.
        #expect(try library.doubledBeats(10, master: 124) == 0)
        #expect(loop.contains(decks.engine.inputTime(.a)))
        #expect(decks.engine.inputTime(.b) > 11)
        decks.setLoop(nil, for: .a)
        #expect(decks.loopBeats(.a) == nil)
        #expect(decks.engine.loop(.a) == nil)
        // Perto do fim, um loop grande não cabe.
        decks.stop()
        decks.clickWave(.a, at: 29)
        decks.setLoop(32, for: .a)
        #expect(decks.loopBeats(.a) == nil)
        #expect(decks.notice == "Não cabe um loop desse tamanho neste ponto da faixa.")
    }

    @Test func removingATrackEmptiesItsDeck() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        #expect(decks.saveMashup())
        decks.toggleTest()
        try library.play(1)
        // A parceira some da coleção: o deck B esvazia, o mashup salvo com ela some, o A continua.
        library.model.removeFromCollection([library.ids[1]])
        await decks.settle()
        #expect(decks.state(.b).track == nil)
        #expect(decks.engine.duration(.b) == 0)
        #expect(decks.state(.a).track?.title == "Âncora")
        #expect(decks.ideas.map(\.track.title) == ["Vizinha", "Sobe um"])
        #expect(library.model.mashupCount == 0)
        try library.play(0.5)
        #expect(decks.engine.isPlaying(.a))
        // A âncora some: tudo esvazia.
        library.model.removeFromCollection([library.ids[0]])
        try library.play(0.2)
        #expect(decks.state(.a).track == nil)
        #expect(decks.ideas.isEmpty)
        #expect(decks.masterBPM == nil)
        #expect(!decks.isTesting)
        #expect(decks.ideaCounterText == "0 / 0")
    }

    @Test func ideaFilterNarrowsTheList() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        var filter = IdeaFilter()
        filter.bpmRange = 126...130
        decks.ideaFilter = filter
        await decks.settle()
        #expect(decks.ideas.map(\.track.title) == ["Vizinha"])
        #expect(decks.state(.b).track?.title == "Vizinha")
        // Só as faixas de uma playlist.
        let playlist = try library.model.playlistStore.create(name: "Só estas")
        try library.model.playlistStore.add(trackIDs: [library.ids[3], library.ids[4]], to: playlist.id)
        filter = IdeaFilter()
        filter.playlistID = playlist.id
        decks.ideaFilter = filter
        await decks.settle()
        #expect(decks.ideas.map(\.track.title) == ["Sobe um"])
        // Filtro que não deixa nada: a faixa do deck B fica, e o contador avisa.
        filter.energyRange = 9...10
        decks.ideaFilter = filter
        #expect(decks.ideas.isEmpty)
        #expect(decks.ideaCounterText == "0 / 0")
        #expect(decks.state(.b).track?.title == "Sobe um")
        decks.ideaFilter = IdeaFilter()
        #expect(decks.ideas.count == 3)
        #expect(decks.ideaCounterText == "3 / 3")
    }

    @Test func dynamicListFollowsTheLoadedTrack() async throws {
        let library = try DeckLibrary([
            Spec(title: "Referência", key: "8A", energy: 6),
            Spec(title: "Combina", key: "9A", energy: 7),
            Spec(title: "Energia longe", key: "8A", energy: 9),
            Spec(title: "Outro tom", key: "2B", energy: 6),
        ])
        let model = library.model
        #expect(model.dynamicCount == 0)
        await library.load(0)
        #expect(model.dynamicCount == 1)
        model.sidebarSelection = .dynamic
        #expect(model.tracks.map(\.title) == ["Combina"])
        #expect(model.listTitle == "Combinam com a faixa")
        // Outra faixa no deck A refaz a lista.
        await library.load(1)
        #expect(model.tracks.map(\.title) == ["Referência"])
        // Na coleção, vale a faixa carregada no painel.
        model.tab = .collection
        model.load(trackID: library.ids[0], autoplay: false)
        #expect(model.tracks.map(\.title) == ["Combina"])
        #expect(model.dynamicCount == 1)
        model.load(trackID: library.ids[3], autoplay: false)
        #expect(model.tracks.isEmpty)
        #expect(model.dynamicCount == 0)
    }

    @Test func doubleClickGoesToTheDeckOnlyInTheDecksTab() async throws {
        let library = try Self.library()
        let model = library.model
        model.tab = .collection
        model.activate(trackID: library.ids[0], autoplay: false)
        await library.decks.settle()
        #expect(model.loadedTrack?.title == "Âncora")
        #expect(library.decks.state(.a).track == nil)
        model.tab = .decks
        #expect(!model.player.isPlaying)
        model.activate(trackID: library.ids[2])
        await library.decks.settle()
        #expect(library.decks.state(.a).track?.title == "Vizinha")
        #expect(model.loadedTrack?.title == "Âncora")
        // Sair da aba Decks para o som dos decks.
        library.decks.toggleTest()
        #expect(library.decks.isTesting)
        model.tab = .guide
        try library.play(0.2)
        #expect(!library.decks.isTesting)
        #expect(!library.decks.engine.isPlaying(.a))
        #expect(AppTab.allCases.map(\.title) == ["Coleção", "Decks", "Guia", "Ajustes"])
    }

    // MARK: - Achados da revisão independente

    @Test func transposedDeckKeepsItsChordDegrees() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.previousIdea()                   // "Sobe um": 5A, toca um semitom acima
        await decks.settle()
        #expect(decks.state(.b).semitones == 1)
        // Os acordes guardados são os do áudio original: os graus se contam a partir do tom original.
        #expect(decks.chordKey(.b) == MusicalKey(code: "5A"))
        // O tom mostrado é o que está soando.
        #expect(decks.soundingKey(.b) == MusicalKey(code: "12A"))
        #expect(decks.soundingKey(.a) == MusicalKey(code: "12A"))
        #expect(DecksModel(tracks: library.model.trackStore, playlists: library.model.playlistStore,
                           mashups: library.model.mashupStore, engine: DeckEngine(offline: true)) { _ in }.soundingKey(.a) == nil)
    }

    @Test func longTrackWarnsAndStillLetsCuesBeEdited() async throws {
        let library = try DeckLibrary([Spec(title: "Gravação longa", key: "12A", bpm: 124, seconds: 30, cues: [0, 8])])
        let decks = library.decks
        decks.maxDeckSeconds = 10
        await library.load(0)
        let state = decks.state(.a)
        // O deck avisa que só toca o começo, mas a faixa funciona: tem som e os cues podem ser mexidos.
        #expect(state.warning == "Faixa longa: o deck toca só os primeiros 10 segundos.")
        #expect(state.message == nil)
        #expect(decks.engine.duration(.a) == 10)
        #expect(decks.canEditCues(.a))
        decks.clickWave(.a, at: 4)
        decks.stop()
        decks.addCue(.a)
        await decks.settle()
        #expect(decks.state(.a).cues.count == 3)
        // Uma faixa que cabe não tem aviso.
        decks.maxDeckSeconds = 900
        await library.load(0)
        #expect(decks.state(.a).warning == nil)
        #expect(decks.engine.duration(.a) == 30)
    }

    @Test func trackAnalysedAfterLoadingGetsItsWaveAndIdeas() async throws {
        var waiting = Spec(title: "Acabou de entrar", key: "12A", bpm: 124, cues: [0, 8])
        waiting.analysed = false
        let library = try DeckLibrary([waiting, Spec(title: "Parceira", key: "12A", bpm: 124)])
        let decks = library.decks
        await library.load(0)
        // Ainda na fila de análise: toca, mas sem onda, sem cues e sem ideias.
        #expect(decks.state(.a).track?.state == .queued)
        #expect(decks.state(.a).waveform == nil)
        #expect(decks.ideas.isEmpty)
        #expect(decks.ideasHint == "Esta faixa ainda não tem tom e BPM: sem a análise não há como sugerir parceiras.")
        // A análise termina.
        waiting.analysed = true
        try library.model.trackStore.saveAnalysis(DeckLibrary.analysis(waiting), for: library.ids[0])
        library.model.reload()
        await decks.settle()
        let state = decks.state(.a)
        #expect(state.track?.state == .ready)
        #expect(state.waveform != nil)
        #expect(state.cues.count == 2)
        #expect(state.tempo?.bpm == 124)
        #expect(decks.masterBPM == 124)
        // E a primeira ideia entra no deck B, que estava vazio.
        #expect(decks.ideas.map(\.track.title) == ["Parceira"])
        #expect(decks.state(.b).track?.title == "Parceira")
        #expect(decks.ideasHint == nil)

        // "Analisar de novo" com a faixa no deck: o deck passa a mostrar o resultado novo.
        try library.model.trackStore.setState(.queued, for: library.ids[0])
        library.model.reload()
        waiting.cues = [0, 4, 8, 12]
        try library.model.trackStore.saveAnalysis(DeckLibrary.analysis(waiting), for: library.ids[0])
        library.model.reload()
        #expect(decks.state(.a).cues.count == 4)
        // A parceira que já estava no deck B não é trocada por isso.
        #expect(decks.state(.b).track?.title == "Parceira")
    }

    @Test func handPickedPartnerSurvivesAdjustments() async throws {
        let library = try Self.library()
        let decks = library.decks
        // Um mashup salvo com uma parceira que não está entre as ideias ("Outro mundo"), um semitom abaixo.
        try library.model.mashupStore.save(trackA: library.ids[0], trackB: library.ids[4], shiftA: 0, shiftB: -1, masterBPM: 124)
        decks.loadPair(try #require(try library.model.mashupStore.all().first))
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Outro mundo")
        #expect(decks.ideaCounterText == "0 / 3")
        // Mexer no BPM mestre, no filtro, no tom do deck A ou na chave não troca a faixa que o dono escolheu.
        decks.setMasterBPM(125)
        var filter = IdeaFilter()
        filter.energyRange = 5...7
        decks.ideaFilter = filter
        decks.setSemitones(1, for: .a)
        decks.mode = .djMix
        decks.mode = .mashup
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Outro mundo")
        #expect(decks.state(.b).semitones == -1)
        // "Carregar no deck B" também é escolha do dono.
        decks.setSemitones(0, for: .a)
        decks.load(trackID: library.ids[3], on: .b)          // "Sobe um": a proposta seria +1
        await decks.settle()
        decks.setMasterBPM(124)
        #expect(decks.state(.b).track?.title == "Sobe um")
        #expect(decks.state(.b).semitones == 0)
        // Pedir uma ideia pelas setas volta a deixar o Clave escolher e propor o tom.
        decks.nextIdea()
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Mesmo tom")
        decks.previousIdea()
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Sobe um")
        #expect(decks.state(.b).semitones == 1)
        // Um tom mudado à mão no deck B fica, mesmo quando as ideias são refeitas.
        decks.setSemitones(-2, for: .b)
        decks.ideaFilter = IdeaFilter()
        decks.setMasterBPM(123)
        #expect(decks.state(.b).track?.title == "Sobe um")
        #expect(decks.state(.b).semitones == -2)
    }

    @Test func failedPartnerDoesNotLeaveATestWaiting() async throws {
        let library = try Self.library()
        await library.load(0)
        let decks = library.decks
        decks.toggleTest()
        try library.play(1)
        // A próxima ideia some do disco entre a lista ser feita e o dono clicar.
        try FileManager.default.removeItem(at: library.folder.appendingPathComponent("deck-2.wav"))
        decks.nextIdea()
        await decks.settle()
        #expect(decks.state(.b).message == "Arquivo não encontrado.")
        decks.togglePlay(.a)                               // o dono pausa o deck A
        try library.play(0.2)
        #expect(!decks.engine.isPlaying(.a))
        // Mais tarde ele põe outra faixa no deck B: nada pode começar a tocar sozinho.
        decks.load(trackID: library.ids[1], on: .b)
        await decks.settle()
        try library.play(0.3)
        #expect(!decks.engine.isPlaying(.a) && !decks.engine.isPlaying(.b))
        #expect(!decks.isTesting)

        // Pausar o deck A enquanto a parceira nova ainda carrega também cancela a retomada do teste.
        decks.toggleTest()
        try library.play(0.5)
        decks.nextIdea()
        decks.togglePlay(.a)
        await decks.settle()
        try library.play(0.3)
        #expect(!decks.engine.isPlaying(.a) && !decks.engine.isPlaying(.b))
    }

    @Test func playingOneDeckAfterATestIsNotATest() async throws {
        let library = try DeckLibrary([
            Spec(title: "Curta", key: "12A", bpm: 124, seconds: 3),
            Spec(title: "Curta também", key: "12A", bpm: 124, seconds: 3),
        ])
        await library.load(0)
        let decks = library.decks
        decks.toggleTest()
        try library.play(4)                                // as duas acabam sozinhas
        #expect(!decks.isTesting)
        decks.togglePlay(.a)                               // o dono ouve só o deck A
        try library.play(0.5)
        #expect(decks.engine.isPlaying(.a))
        #expect(!decks.isTesting)
    }

    @Test func testWaitsForDeckAToo() async throws {
        let library = try Self.library()
        library.model.activate(trackID: library.ids[0])
        // A faixa do deck A ainda está sendo lida: o teste começa sozinho quando as duas estiverem prontas.
        library.decks.toggleTest()
        #expect(library.decks.notice == "O teste começa assim que as faixas terminarem de carregar.")
        await library.decks.settle()
        try library.play(0.5)
        #expect(library.decks.isTesting)
        #expect(library.decks.engine.isPlaying(.a) && library.decks.engine.isPlaying(.b))
    }

    @Test func manualBPMKeepsTheGridInStep() async throws {
        let library = try Self.library()
        // O dono corrigiu o BPM da parceira à mão (128 → 126): a grade do deck tem de andar no BPM que vale.
        var edit = TrackEdit()
        edit.bpm = 126
        try library.model.trackStore.edit(ids: [library.ids[2]], edit)
        library.model.reload()
        await library.load(0)
        let decks = library.decks
        decks.nextIdea()                       // "Vizinha"
        await decks.settle()
        #expect(decks.state(.b).track?.title == "Vizinha")
        #expect(decks.bpmText(.b) == "126 → 124 BPM")
        #expect(decks.state(.b).tempo?.bpm == 126)
        #expect(decks.state(.b).tempo?.firstBeat == 0)
        // Assim a conta do encaixe e o andamento do deck usam o mesmo número, e as batidas não se separam.
        decks.toggleTest()
        try library.play(20)
        #expect(try Self.beatOffset(decks) < 0.01)
    }

    @Test func setExclusionOnlyCoversWhatWasSavedHere() async throws {
        let library = try Self.library()
        // Uma playlist que já tinha a "Vizinha" antes de o set começar.
        let playlist = try library.model.playlistStore.create(name: "Set antigo")
        try library.model.playlistStore.add(trackIDs: [library.ids[2]], to: playlist.id)
        await library.load(0)
        let decks = library.decks
        decks.mode = .djMix
        await decks.settle()
        #expect(decks.saveToPlaylist(playlist.id))         // Âncora e "Mesmo tom" entram no set
        await decks.settle()
        // Só o que foi salvo pelos decks nesta abertura deixa de ser ideia; a "Vizinha", que já estava lá, continua.
        #expect(decks.ideas.map(\.track.title) == ["Vizinha"])
        #expect(decks.state(.b).track?.title == "Vizinha")
    }

    @Test func arrowShortcutsDoNothingInTheDecksTab() async throws {
        let library = try Self.library()
        let model = library.model
        #expect(model.tab == .decks)
        // ⌘↓ e ⌘↑ são do painel da Coleção. Na aba Decks ele está escondido e não pode começar a tocar.
        model.loadNextTrack()
        model.loadPreviousTrack()
        #expect(model.loadedTrack == nil)
        #expect(!model.player.isPlaying)
    }

    @Test func emptyIdeasSayWhy() async throws {
        let library = try DeckLibrary([
            Spec(title: "Âncora", key: "12A", bpm: 124),
            Spec(title: "Parceira", key: "12A", bpm: 124),
            Spec(title: "Sem tom", key: nil, bpm: 124),
            Spec(title: "Sozinha no mundo", key: "6B", bpm: 60),
        ])
        let decks = library.decks
        #expect(decks.ideasHint == nil)                    // nada no deck A: não há o que explicar
        await library.load(0)
        #expect(decks.ideasHint == nil)
        var filter = IdeaFilter()
        filter.energyRange = 9...10
        decks.ideaFilter = filter
        #expect(decks.ideasHint == "Nenhuma ideia passa pelo filtro de agora.")
        decks.ideaFilter = IdeaFilter()
        await library.load(2)
        #expect(decks.ideasHint == "Esta faixa ainda não tem tom e BPM: sem a análise não há como sugerir parceiras.")
        await library.load(3)
        #expect(decks.ideasHint == "Nenhuma faixa da coleção combina com esta em tom e andamento.")
    }

    @Test func cuesEditedInOnePlaceShowUpInTheOther() async throws {
        let library = try Self.library()
        let model = library.model
        await library.load(0)
        model.tab = .collection
        model.load(trackID: library.ids[0], autoplay: false)
        // Um cue apagado no painel da coleção some do deck que tem a mesma faixa.
        let cue = try #require(model.cues.first)
        model.deleteCue(id: cue.id)
        #expect(library.decks.state(.a).cues.count == 2)
        // E um cue apagado no deck some do painel.
        let other = try #require(library.decks.state(.a).cues.first)
        library.decks.deleteCue(.a, id: other.id)
        await library.decks.settle()
        #expect(model.cues.count == 1)
    }
}
