import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

struct MixIdeasTests {
    static func track(
        _ id: Int64, _ title: String = "", key: String?, bpm: Double? = 124, energy: Int? = 6, state: TrackState = .ready
    ) -> Track {
        Track(
            id: id, path: "/musicas/\(id).mp3", title: title.isEmpty ? "Faixa \(id)" : title, artist: "", album: "", genre: "",
            comment: "", duration: 200, format: "mp3", addedAt: Date(timeIntervalSince1970: 0), state: state,
            errorMessage: nil, bpm: bpm, key: key.flatMap { MusicalKey(code: $0) }, energy: energy, rating: 0,
            cueCount: 0, needsImprovement: false, playlistPosition: nil)
    }

    static let anchor = track(1, "Âncora", key: "12A")

    static func ids(_ candidates: [Track], mode: MixMode = .mashup, anchor: Track = anchor, shift: Int = 0,
                    master: Double? = nil, filter: IdeaFilter = IdeaFilter()) -> [Int64] {
        MixIdeas.ideas(for: anchor, anchorShift: shift, masterBPM: master, among: candidates, mode: mode, filter: filter).map(\.id)
    }

    @Test func anchorWithoutKeyOrTempoHasNoIdeas() {
        let candidates = [Self.track(2, key: "12A")]
        #expect(Self.ids(candidates, anchor: Self.track(1, key: nil)).isEmpty)
        #expect(Self.ids(candidates, anchor: Self.track(1, key: "12A", bpm: nil)).isEmpty)
        #expect(Self.ids(candidates, anchor: Self.track(1, key: "12A", bpm: 0)).isEmpty)
        #expect(Self.ids(candidates) == [2])
        #expect(Self.ids([]).isEmpty)
    }

    @Test func mashupPrefersKeysThatAlreadyMatch() {
        let candidates = [
            Self.track(6, key: "10A"),   // precisa de +2
            Self.track(5, key: "5A"),    // precisa de +1
            Self.track(3, key: "11A"),   // vizinha
            Self.track(4, key: "12B"),   // relativo
            Self.track(2, key: "12A"),   // o mesmo tom
            Self.track(7, key: "9B"),    // precisaria de 3: fica de fora
        ]
        #expect(Self.ids(candidates) == [2, 4, 3, 5, 6])
    }

    @Test func mashupProposesSmallTranspositions() throws {
        let ideas = MixIdeas.ideas(for: Self.anchor, among: [Self.track(5, key: "5A"), Self.track(2, key: "11A")], mode: .mashup)
        let shifted = try #require(ideas.first { $0.id == 5 })
        #expect(shifted.semitones == 1)
        #expect(shifted.resultKey == MusicalKey(code: "12A"))
        #expect(shifted.relation == .same)
        let untouched = try #require(ideas.first { $0.id == 2 })
        #expect(untouched.semitones == 0)
        #expect(untouched.resultKey == MusicalKey(code: "11A"))
        #expect(untouched.relation == .neighbor)
        #expect(untouched.rate == 1)
    }

    @Test func mashupAcceptsHalfAndDoubleTempo() throws {
        let ideas = MixIdeas.ideas(
            for: Self.anchor, among: [Self.track(2, key: "12A", bpm: 62), Self.track(3, key: "12A", bpm: 248)], mode: .mashup)
        #expect(ideas.map(\.id).sorted() == [2, 3])
        #expect(ideas.allSatisfy { $0.rate == 1 })
    }

    @Test func tooMuchTempoChangeIsLeftOut() {
        let candidates = [
            Self.track(2, key: "12A", bpm: 150),   // 17 % mais lenta: fora
            Self.track(3, key: "12A", bpm: 139),   // 11 %: entra
            Self.track(4, key: "12A", bpm: 110),   // 13 % mais rápida: fora
            Self.track(5, key: "12A", bpm: 111),   // 12 %: entra
        ]
        #expect(Set(Self.ids(candidates)) == [3, 5])
    }

    @Test func closerTempoComesBeforeCloserEnergy() {
        let candidates = [
            Self.track(2, key: "12A", bpm: 126, energy: 6),     // 1,6 % de andamento
            Self.track(3, key: "12A", bpm: 124, energy: 3),     // andamento igual, energia longe
            Self.track(4, key: "12A", bpm: 124.2, energy: 6),   // quase igual: conta como igual, energia igual
            Self.track(5, "Aaa", key: "12A", bpm: 124, energy: 3),
        ]
        #expect(Self.ids(candidates) == [4, 5, 3, 2])
    }

    @Test func anchorShiftChangesTheList() throws {
        let candidates = [Self.track(2, key: "12A"), Self.track(5, key: "5A")]
        // Com a âncora um semitom abaixo (12A → 5A), quem combina sem mexer passa a ser a faixa em 5A.
        let ideas = MixIdeas.ideas(for: Self.anchor, anchorShift: -1, among: candidates, mode: .mashup)
        #expect(ideas.map(\.id) == [5, 2])
        #expect(ideas[0].semitones == 0)
        #expect(ideas[1].semitones == -1)
        #expect(ideas[1].resultKey == MusicalKey(code: "5A"))
    }

    @Test func masterBPMChangesTheList() {
        let candidates = [Self.track(2, key: "12A", bpm: 124), Self.track(3, key: "12A", bpm: 150)]
        #expect(Self.ids(candidates) == [2])
        #expect(Self.ids(candidates, master: 150) == [3])
        // BPM mestre inválido vale como "o da âncora".
        #expect(Self.ids(candidates, master: 0) == [2])
    }

    @Test func filterByBpmAndEnergy() {
        let candidates = [
            Self.track(2, key: "12A", bpm: 124, energy: 6), Self.track(3, key: "12A", bpm: 127, energy: 6),
            Self.track(4, key: "12A", bpm: 124, energy: 3), Self.track(5, key: "12A", bpm: 124, energy: nil),
        ]
        var filter = IdeaFilter()
        #expect(!filter.isActive)
        filter.bpmRange = 120...125
        #expect(filter.isActive)
        #expect(Set(Self.ids(candidates, filter: filter)) == [2, 4, 5])
        filter.energyRange = 5...7
        #expect(Self.ids(candidates, filter: filter) == [2])
        filter.bpmRange = nil
        #expect(Set(Self.ids(candidates, filter: filter)) == [2, 3])
        filter.energyRange = nil
        filter.playlistID = 3
        #expect(filter.isActive)
    }

    @Test func djMixNeedsCompatibleKeyAndCloseEnergy() {
        let candidates = [
            Self.track(2, "Vizinha forte", key: "11A", energy: 8),
            Self.track(3, "Mesmo tom", key: "12A", energy: 7),
            Self.track(4, "Relativo", key: "12B", energy: 6),
            Self.track(5, "Precisa transpor", key: "5A", energy: 6),
            Self.track(6, "Energia longe", key: "12A", energy: 9),
            Self.track(7, "Sem energia", key: "12A", energy: nil),
            Self.track(8, "Rápida demais", key: "12A", bpm: 135),
            Self.track(9, "No limite", key: "1A", bpm: 134),
        ]
        let ideas = MixIdeas.ideas(for: Self.anchor, among: candidates, mode: .djMix)
        // Mesmo tom primeiro (a de energia mais próxima antes), depois o relativo, depois as vizinhas.
        #expect(ideas.map(\.id) == [3, 7, 4, 9, 2])
        #expect(ideas.allSatisfy { $0.semitones == 0 })
    }

    @Test func unanalysedTracksAndTheAnchorItselfStayOut() {
        let candidates = [
            Self.anchor,
            Self.track(2, key: "12A", state: .queued),
            Self.track(3, key: nil),
            Self.track(4, key: "12A", bpm: nil),
            Self.track(5, key: "12A", state: .failed),
            Self.track(6, key: "12A"),
        ]
        #expect(Self.ids(candidates) == [6])
        #expect(Self.ids(candidates, mode: .djMix) == [6])
    }

    @Test func mixPointsUseTheEndOfAAndTheStartOfB() {
        let tempo = TempoResult(bpm: 120, firstBeat: 0, confidence: 1)
        func cues(_ times: [Double]) -> [CuePoint] { times.map { CuePoint(time: $0, name: "", isAutomatic: true) } }
        // O cue em 195 s deixa só 5 s até o fim: vale o de 150 s.
        let points = MixIdeas.mixPoints(
            cuesA: cues([195, 0, 150, 60]), tempoA: tempo, durationA: 200, cuesB: cues([30, 4]), tempoB: tempo)
        #expect(points.a == 150)
        #expect(points.b == 4)
    }

    @Test func mixPointsWithoutCuesOrGrid() {
        let tempo = TempoResult(bpm: 120, firstBeat: 0.37, confidence: 1)
        let late = [CuePoint(time: 198, name: "", isAutomatic: true)]
        // Sem cue que sirva: 32 batidas antes do fim, em cima da batida.
        let onGrid = MixIdeas.mixPoints(cuesA: late, tempoA: tempo, durationA: 200, cuesB: [], tempoB: tempo)
        #expect(abs(onGrid.a - tempo.nearestBeat(to: 184)) < 1e-9)
        #expect(onGrid.b == 0.37)
        // Sem grade: 30 segundos antes do fim; a parceira começa do zero.
        let free = MixIdeas.mixPoints(cuesA: [], tempoA: nil, durationA: 200, cuesB: [], tempoB: nil)
        #expect(free.a == 170)
        #expect(free.b == 0)
        // Faixa curta: nunca antes do começo.
        #expect(MixIdeas.mixPoints(cuesA: [], tempoA: nil, durationA: 10, cuesB: [], tempoB: nil).a == 0)
        #expect(MixIdeas.mixPoints(cuesA: [], tempoA: tempo, durationA: 5, cuesB: [], tempoB: nil).a >= 0)
    }
}
