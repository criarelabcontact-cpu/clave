import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import ClaveStems
import Foundation
import Observation

/// O que a tela mostra de um deck.
struct DeckState {
    var track: Track?
    var cues: [CuePoint] = []
    var segmentEnergies: [Int] = []
    var waveform: WaveformPeaks?
    var analyzedSeconds = 0.0
    var tempo: TempoResult?
    var chords: [ChordEvent] = []
    /// Quantos semitons o deck está acima (+) ou abaixo (−) do tom original.
    var semitones = 0
    var loopBeats: Double?
    var selectedCueID: UUID?
    /// 1, 2, 4 ou 8 vezes.
    var zoom = 1
    /// Erro do deck: o som não abriu (arquivo sumido ou ilegível).
    var message: String?
    /// Aviso que não impede de usar o deck (faixa longa, tocada só em parte).
    var warning: String?
    var isLoading = false
    /// Como estão os stems da faixa (separando, prontos…).
    var stemStatus = StemStatus.none
    /// O nível de cada parte (voz, melodia, baixo, bateria), de 0 a 1.
    var stemLevels = [1.0, 1.0, 1.0, 1.0]
    /// Quais partes entram na mistura. Desligar uma parte guarda o nível dela para quando voltar.
    var stemEnabled = [true, true, true, true]
}

/// Atalhos do menu Stems.
enum StemPreset {
    /// Tudo ligado, no nível cheio.
    case all
    case onlyVoice, withoutVoice, onlyDrums, withoutDrums
}

/// A aba Decks: duas faixas lado a lado, as ideias de parceira para a faixa do deck A e o teste das duas juntas.
@MainActor
@Observable
final class DecksModel {
    let engine: DeckEngine
    @ObservationIgnored private let tracks: TrackStore
    @ObservationIgnored private let playlists: PlaylistStore
    @ObservationIgnored private let mashups: MashupStore
    /// Quem faz os stems. `nil` = o app está sem o modelo de separação.
    @ObservationIgnored private let stems: StemService?
    /// Separar os stems sozinho quando uma faixa entra num deck.
    @ObservationIgnored var stemsAutomatic = true
    /// Chamado quando algo que a coleção mostra mudou; vem o id da faixa cujos cues mudaram, se for o caso.
    @ObservationIgnored private let onChange: (Int64?) -> Void

    private var decks = [DeckState(), DeckState()]
    private var storedMode = MixMode.mashup
    private var storedFilter = IdeaFilter()
    private(set) var ideas: [MixIdea] = []
    private(set) var ideaIndex: Int?
    /// O BPM em que as duas faixas tocam. `nil` sem faixa no deck A (ou com ela sem BPM).
    private(set) var masterBPM: Double?
    private var masterIsManual = false
    private var testing = false
    /// Frase curta para o meio da tela: por que as faixas não casaram, o que foi salvo.
    private(set) var notice: String?
    /// A playlist em que o set está sendo montado e as faixas que os decks já puseram nela nesta abertura
    /// do app: no DJ mix, essas não voltam como ideia de próxima faixa.
    private var setPlaylistID: Int64?
    private var usedInSet: Set<Int64> = []
    /// A faixa do deck B foi escolhida pelo dono (mashup salvo, "Carregar no deck B"): refazer as ideias
    /// não a troca nem mexe no tom dela.
    private var partnerPinned = false
    /// O tom do deck B foi mudado à mão: refazer as ideias não põe de volta o tom proposto.
    private var partnerShiftIsManual = false
    /// Quanto de cada faixa o deck lê, em segundos (os testes baixam isto).
    @ObservationIgnored var maxDeckSeconds = DeckAudio.maxSeconds
    @ObservationIgnored private var decodeTasks: [Task<DeckAudio, Error>?] = [nil, nil]
    @ObservationIgnored private var loadTasks: [Task<Void, Never>?] = [nil, nil]
    @ObservationIgnored private var energyTasks: [Task<Void, Never>?] = [nil, nil]
    @ObservationIgnored private var generations = [0, 0]
    /// O teste foi pedido (ou a ideia foi trocada no meio dele) e espera a faixa do deck B carregar.
    @ObservationIgnored private var testWhenLoaded = false

    init(
        tracks: TrackStore, playlists: PlaylistStore, mashups: MashupStore, engine: DeckEngine,
        stems: StemService? = nil, onChange: @escaping (Int64?) -> Void
    ) {
        self.tracks = tracks
        self.playlists = playlists
        self.mashups = mashups
        self.stems = stems
        self.engine = engine
        self.onChange = onChange
    }

    func state(_ deck: DeckID) -> DeckState { decks[deck.rawValue] }

    /// O tom em que o deck está soando, já com a transposição. É o que a tela mostra.
    func soundingKey(_ deck: DeckID) -> MusicalKey? {
        decks[deck.rawValue].track?.key.map { MixMath.transposed($0, by: decks[deck.rawValue].semitones) }
    }

    /// O tom a partir do qual os graus dos acordes do deck são contados: o original da faixa. Os acordes
    /// guardados são os do áudio como foi gravado; transposto, tudo sobe junto e os graus não mudam.
    func chordKey(_ deck: DeckID) -> MusicalKey? {
        decks[deck.rawValue].track?.key
    }

    /// Por que não há ideias para a faixa do deck A. `nil` quando há ideias ou não há faixa.
    var ideasHint: String? {
        guard let anchor = decks[0].track, ideas.isEmpty else { return nil }
        if anchor.key == nil || Self.validBPM(anchor.bpm) == nil {
            return L("Esta faixa ainda não tem tom e BPM: sem a análise não há como sugerir parceiras.")
        }
        if storedFilter.isActive { return L("Nenhuma ideia passa pelo filtro de agora.") }
        return L("Nenhuma faixa da coleção combina com esta em tom e andamento.")
    }

    // MARK: - Modo e filtro

    var mode: MixMode {
        get { storedMode }
        set {
            guard newValue != storedMode else { return }
            stop()
            storedMode = newValue
            refreshIdeas(.replaceIfGone)
        }
    }

    var ideaFilter: IdeaFilter {
        get { storedFilter }
        set {
            guard newValue != storedFilter else { return }
            storedFilter = newValue
            refreshIdeas(.replaceIfGone)
        }
    }

    /// "1 / 7". Sem ideias, ou com uma faixa no deck B que não é uma delas, o primeiro número é 0.
    var ideaCounterText: String {
        "\(ideaIndex.map { $0 + 1 } ?? 0) / \(ideas.count)"
    }

    /// `true` enquanto o teste das duas faixas está tocando. Volta a `false` sozinho quando as duas acabam.
    var isTesting: Bool {
        testing && (engine.isPlaying(.a) || engine.isPlaying(.b))
    }

    /// O tamanho do loop ligado no deck, em batidas.
    func loopBeats(_ deck: DeckID) -> Double? {
        engine.loop(deck) == nil ? nil : decks[deck.rawValue].loopBeats
    }

    // MARK: - Carregar

    /// Dois cliques numa faixa da tabela: ela vira a âncora (deck A) e a primeira ideia entra no deck B.
    func loadAnchor(trackID: Int64) {
        guard let track = try? tracks.track(id: trackID) else { return }
        stop()
        notice = nil
        masterIsManual = false
        masterBPM = Self.validBPM(track.bpm)
        put(track, on: .a, semitones: 0)
        refreshIdeas(.loadFirst)
        onChange(nil)
    }

    /// Põe uma faixa qualquer num deck, sem mexer no outro.
    func load(trackID: Int64, on deck: DeckID) {
        guard let track = try? tracks.track(id: trackID) else { return }
        if deck == .a {
            masterIsManual = false
            masterBPM = Self.validBPM(track.bpm)
        }
        put(track, on: deck, semitones: 0)
        if deck == .b {
            partnerPinned = true
            partnerShiftIsManual = false
        }
        refreshIdeas(.keep)
        onChange(nil)
    }

    /// Abre um mashup salvo: as duas faixas, com as transposições e o BPM de quando foi guardado.
    func loadPair(_ mashup: Mashup) {
        stop()
        notice = nil
        let saved = Self.validBPM(mashup.masterBPM)
        masterBPM = saved ?? Self.validBPM(mashup.trackA.bpm)
        masterIsManual = saved != nil && saved != Self.validBPM(mashup.trackA.bpm)
        put(mashup.trackA, on: .a, semitones: mashup.shiftA)
        put(mashup.trackB, on: .b, semitones: mashup.shiftB)
        partnerPinned = true
        partnerShiftIsManual = true
        refreshIdeas(.keep)
        onChange(nil)
    }

    /// Mostra a faixa no deck e manda ler o som dela. Com `audio`, usa o som que já estava na memória.
    private func put(
        _ track: Track, on deck: DeckID, semitones: Int, audio: DeckAudio? = nil, at position: Double = 0, playing: Bool = false
    ) {
        let index = deck.rawValue
        cancelWork(index)
        // Uma faixa nova no deck desfaz o pedido de "tocar quando carregar" que estivesse esperando.
        testWhenLoaded = false

        var state = DeckState()
        state.track = track
        state.semitones = max(-6, min(6, semitones))
        state.zoom = decks[index].zoom
        decks[index] = state
        applyAnalysis(try? tracks.analysis(for: track.id), to: index)
        engine.setSemitones(state.semitones, for: deck)
        applyRates()

        if let audio {
            engine.install(audio, on: deck)
            if playing {
                engine.start(a: deck == .a ? position : nil, b: deck == .b ? position : nil)
            } else {
                engine.seek(deck, to: position)
            }
            stemsArrived(deck)
            return
        }
        engine.install(nil, on: deck)
        guard FileManager.default.fileExists(atPath: track.path) else {
            decks[index].message = L("Arquivo não encontrado.")
            return
        }
        decks[index].isLoading = true
        let generation = generations[index]
        let url = track.url
        let limit = maxDeckSeconds
        // Ler e converter a faixa inteira leva alguns décimos de segundo: fora da linha principal. A leitura
        // fica guardada para poder ser cancelada se o dono trocar de faixa antes de ela terminar.
        let decode = Task.detached(priority: .userInitiated) { try DeckAudio.decode(url: url, maxSeconds: limit) }
        decodeTasks[index] = decode
        loadTasks[index] = Task { [weak self] in
            let result = await decode.result
            guard let self, self.generations[index] == generation else { return }
            self.loadTasks[index] = nil
            self.decodeTasks[index] = nil
            self.decks[index].isLoading = false
            switch result {
            case .success(let audio):
                self.engine.install(audio, on: deck)
                self.stemsArrived(deck)
                if audio.wasCut {
                    self.decks[index].warning = L("Faixa longa: o deck toca só os primeiros \(DeckAudio.limitText(limit)).")
                }
                // O teste pedido enquanto as faixas carregavam começa quando as duas estiverem prontas.
                if self.testWhenLoaded, !self.decks[0].isLoading, !self.decks[1].isLoading { self.beginTest() }
            case .failure(let error):
                let gone = (error as? CocoaError)?.code == .fileNoSuchFile
                self.decks[index].message = gone ? L("Arquivo não encontrado.") : L("Não consegui abrir este arquivo de áudio.")
                self.testWhenLoaded = false
            }
        }
    }

    /// Para o que estiver em andamento para este deck (leitura do som, conta de energia).
    private func cancelWork(_ index: Int) {
        generations[index] += 1
        decodeTasks[index]?.cancel()
        decodeTasks[index] = nil
        loadTasks[index]?.cancel()
        loadTasks[index] = nil
        energyTasks[index]?.cancel()
        energyTasks[index] = nil
        stems?.cancel(id: index)
    }

    // MARK: - Stems

    /// O som da faixa acabou de entrar no deck: é a hora de separar (ou de dizer por que não).
    private func stemsArrived(_ deck: DeckID) {
        let index = deck.rawValue
        guard stems != nil else {
            decks[index].stemStatus = .unavailable(StemService.missingText)
            return
        }
        decks[index].stemStatus = .idle
        if stemsAutomatic { separateStems(deck) }
    }

    /// Separa a faixa do deck em voz, melodia, baixo e bateria. Chamado sozinho ao carregar a faixa, ou pelo
    /// dono no menu Stems quando a separação automática está desligada (ou depois de uma falha).
    func separateStems(_ deck: DeckID) {
        let index = deck.rawValue
        guard let stems, let track = decks[index].track, let audio = engine.audio(deck) else { return }
        switch decks[index].stemStatus {
        case .waiting, .separating, .ready: return
        case .none, .idle, .unavailable, .failed: break
        }
        let generation = generations[index]
        stems.request(
            id: index, audio: audio, key: StemCache.key(for: track.url, maxSeconds: maxDeckSeconds),
            update: { [weak self] status in
                guard let self, self.generations[index] == generation else { return }
                self.decks[index].stemStatus = status
            },
            done: { [weak self] ready in
                // Só entram se a faixa do deck ainda for a mesma de quando foram pedidos.
                guard let self, self.generations[index] == generation, self.engine.audio(deck) === audio else { return }
                if self.engine.setStems(ready, for: deck) {
                    self.applyStemGains(deck)
                } else {
                    self.decks[index].stemStatus = .failed(StemService.failedText)
                }
            })
    }

    /// O nível de uma parte, de 0 a 1.
    func setStemLevel(_ level: Double, _ kind: StemKind, for deck: DeckID) {
        decks[deck.rawValue].stemLevels[kind.rawValue] = level.isFinite ? max(0, min(1, level)) : 1
        applyStemGains(deck)
    }

    /// Liga ou desliga uma parte na mistura.
    func setStemEnabled(_ enabled: Bool, _ kind: StemKind, for deck: DeckID) {
        decks[deck.rawValue].stemEnabled[kind.rawValue] = enabled
        applyStemGains(deck)
    }

    func applyStemPreset(_ preset: StemPreset, for deck: DeckID) {
        let index = deck.rawValue
        let voice = StemKind.voice.rawValue, drums = StemKind.drums.rawValue
        switch preset {
        case .all:
            decks[index].stemEnabled = [true, true, true, true]
            decks[index].stemLevels = [1, 1, 1, 1]
        case .onlyVoice: decks[index].stemEnabled = StemKind.allCases.map { $0.rawValue == voice }
        case .withoutVoice: decks[index].stemEnabled = StemKind.allCases.map { $0.rawValue != voice }
        case .onlyDrums: decks[index].stemEnabled = StemKind.allCases.map { $0.rawValue == drums }
        case .withoutDrums: decks[index].stemEnabled = StemKind.allCases.map { $0.rawValue != drums }
        }
        applyStemGains(deck)
    }

    private func applyStemGains(_ deck: DeckID) {
        let state = decks[deck.rawValue]
        engine.setStemGains(zip(state.stemLevels, state.stemEnabled).map { $1 ? $0 : 0 }, for: deck)
    }

    /// Põe no deck o que a análise da faixa traz: onda, cues, energia de cada trecho, grade e acordes.
    private func applyAnalysis(_ analysis: TrackAnalysis?, to index: Int) {
        decks[index].cues = analysis?.cues ?? []
        decks[index].segmentEnergies = analysis?.segmentEnergies ?? []
        decks[index].waveform = analysis?.waveform
        decks[index].analyzedSeconds = analysis?.analyzedSeconds ?? 0
        decks[index].tempo = Self.grid(analysis?.tempo, bpm: decks[index].track?.bpm)
        decks[index].chords = analysis?.chords ?? []
        if let selected = decks[index].selectedCueID, !decks[index].cues.contains(where: { $0.id == selected }) {
            decks[index].selectedCueID = nil
        }
    }

    /// A grade de batidas do deck. Se o dono corrigiu o BPM da faixa à mão, a grade anda no BPM dele, a partir
    /// da mesma primeira batida: o andamento do deck e a conta do encaixe têm de usar o mesmo número.
    private static func grid(_ tempo: TempoResult?, bpm: Double?) -> TempoResult? {
        guard let tempo else { return nil }
        guard let bpm = validBPM(bpm), abs(bpm - tempo.bpm) > 0.005 else { return tempo }
        return TempoResult(bpm: bpm, firstBeat: tempo.firstBeat, confidence: tempo.confidence)
    }

    private func empty(_ deck: DeckID) {
        let index = deck.rawValue
        cancelWork(index)
        if deck == .b {
            partnerPinned = false
            partnerShiftIsManual = false
        }
        let zoom = decks[index].zoom
        decks[index] = DeckState()
        decks[index].zoom = zoom
        engine.install(nil, on: deck)
    }

    /// Espera os carregamentos e as contas em andamento terminarem (para os testes).
    func settle() async {
        for _ in 0..<100 {
            let pending = (loadTasks + energyTasks).compactMap { $0 }
            guard !pending.isEmpty else { break }
            for task in pending { await task.value }
            await Task.yield()
        }
        await stems?.settle()
    }

    // MARK: - Ideias

    private enum PartnerPolicy {
        /// A primeira ideia entra no deck B (ou ele esvazia, se não houver nenhuma).
        case loadFirst
        /// A faixa do deck B fica se ainda for uma das ideias; senão entra a primeira.
        case replaceIfGone
        /// Só refaz a lista; os decks ficam como estão.
        case keep
    }

    private func refreshIdeas(_ policy: PartnerPolicy) {
        guard let anchor = decks[0].track else {
            ideas = []
            ideaIndex = nil
            return
        }
        ideas = MixIdeas.ideas(
            for: anchor, anchorShift: decks[0].semitones, masterBPM: masterBPM, among: candidates(),
            mode: storedMode, filter: storedFilter)
        if policy != .loadFirst, let current = decks[1].track?.id, let index = ideas.firstIndex(where: { $0.id == current }) {
            ideaIndex = index
            // O tom proposto só é reposto se o dono não escolheu a faixa nem o tom à mão.
            if policy == .replaceIfGone, !partnerPinned, !partnerShiftIsManual { applyProposal(ideas[index]) }
            return
        }
        ideaIndex = nil
        switch policy {
        case .keep:
            break
        case .replaceIfGone:
            // A faixa que o dono pôs no deck B fica, mesmo fora das ideias.
            if !ideas.isEmpty, !(partnerPinned && decks[1].track != nil) { select(0) }
        case .loadFirst:
            if ideas.isEmpty { empty(.b) } else { select(0) }
        }
    }

    /// As faixas entre as quais procurar: a coleção, ou a playlist do filtro; só as que têm o arquivo no lugar.
    private func candidates() -> [Track] {
        var filter = TrackFilter()
        var sort = TrackSort.addedAt
        if let playlistID = storedFilter.playlistID {
            filter.list = .playlist(playlistID)
            sort = .playlistPosition
        }
        var found = (try? tracks.tracks(filter, sort: sort, ascending: true)) ?? []
        if storedMode == .djMix, !usedInSet.isEmpty {
            // Montando um set: o que os decks já puseram nele não volta como próxima faixa.
            found.removeAll { usedInSet.contains($0.id) }
        }
        return found.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func select(_ index: Int) {
        guard ideas.indices.contains(index) else { return }
        ideaIndex = index
        let idea = ideas[index]
        let wasTesting = isTesting
        put(idea.track, on: .b, semitones: storedMode == .mashup ? idea.semitones : 0)
        partnerPinned = false
        partnerShiftIsManual = false
        // Trocar de ideia no meio do teste: a parceira nova entra tocando assim que carregar.
        // (Se ela não abriu, não fica nada esperando.)
        testWhenLoaded = wasTesting && decks[1].isLoading
    }

    /// O tom proposto para a parceira que já está no deck B.
    private func applyProposal(_ idea: MixIdea) {
        decks[1].semitones = storedMode == .mashup ? idea.semitones : 0
        engine.setSemitones(decks[1].semitones, for: .b)
        applyRates()
    }

    func nextIdea() { step(1) }
    func previousIdea() { step(-1) }

    private func step(_ offset: Int) {
        guard !ideas.isEmpty else { return }
        let from = ideaIndex ?? (offset > 0 ? -1 : 0)
        select(((from + offset) % ideas.count + ideas.count) % ideas.count)
    }

    // MARK: - Andamento e tom

    private static func validBPM(_ bpm: Double?) -> Double? {
        bpm.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    private func applyRates() {
        for deck in DeckID.allCases {
            let bpm = Self.validBPM(decks[deck.rawValue].track?.bpm)
            let rate = bpm.flatMap { bpm in masterBPM.map { MixMath.rate(trackBPM: bpm, masterBPM: $0) } } ?? 1
            engine.setRate(rate, for: deck)
        }
    }

    /// Define o BPM da sessão. `nil` volta ao BPM da faixa do deck A. Fora de 40…250, é ignorado.
    func setMasterBPM(_ bpm: Double?) {
        if let bpm {
            guard bpm.isFinite, (40...250).contains(bpm) else { return }
            masterBPM = bpm
            masterIsManual = true
        } else {
            masterBPM = Self.validBPM(decks[0].track?.bpm)
            masterIsManual = false
        }
        applyRates()
        refreshIdeas(.replaceIfGone)
        // Com as duas tocando, o deck B é reencaixado no A, para as batidas não ficarem desencontradas.
        if engine.isPlaying(.a), engine.isPlaying(.b) { seekLocked(.b, near: engine.inputTime(.b)) }
    }

    /// Sobe ou desce o tom do deck, de −6 a +6 semitons. No deck A, refaz as ideias.
    func setSemitones(_ semitones: Int, for deck: DeckID) {
        guard (-6...6).contains(semitones), decks[deck.rawValue].track != nil else { return }
        decks[deck.rawValue].semitones = semitones
        engine.setSemitones(semitones, for: deck)
        if deck == .a {
            refreshIdeas(.replaceIfGone)
        } else {
            partnerShiftIsManual = true
        }
    }

    func setZoom(_ zoom: Int, for deck: DeckID) {
        guard [1, 2, 4, 8].contains(zoom) else { return }
        decks[deck.rawValue].zoom = zoom
    }

    /// "12A", ou "5A → 12A, +1 semitom" quando o deck está transposto.
    func keyText(_ deck: DeckID) -> String {
        let state = decks[deck.rawValue]
        guard let key = state.track?.key else { return "—" }
        guard state.semitones != 0 else { return key.code }
        let amount = abs(state.semitones)
        let sign = state.semitones > 0 ? "+" : "−"
        let change = "\(key.code) → \(MixMath.transposed(key, by: state.semitones).code), \(sign)\(amount)"
        return amount == 1 ? L("\(change) semitom") : L("\(change) semitons")
    }

    /// "124 BPM", ou "128 → 124 BPM" quando o deck toca fora do andamento original.
    func bpmText(_ deck: DeckID) -> String {
        guard let bpm = Self.validBPM(decks[deck.rawValue].track?.bpm) else { return L("— BPM") }
        let playing = bpm * engine.rate(deck)
        guard abs(engine.rate(deck) - 1) > 0.0005 else { return L("\(Self.number(bpm)) BPM") }
        return L("\(Self.number(bpm)) → \(Self.number(playing)) BPM")
    }

    private static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded()
            ? String(Int(rounded))
            : String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
    }

    // MARK: - Tocar e testar

    func toggleTest() {
        isTesting ? stop() : beginTest()
    }

    func stop() {
        testing = false
        testWhenLoaded = false
        engine.pauseAll()
    }

    /// Começa (ou retoma) o teste: as duas faixas juntas, com as batidas casadas.
    private func beginTest() {
        testWhenLoaded = false
        notice = nil
        for deck in DeckID.allCases where engine.duration(deck) == 0 && !decks[deck.rawValue].isLoading {
            notice = L("Não há som no deck \(deck.letter) para testar.")
            return
        }
        guard engine.duration(.a) > 0, engine.duration(.b) > 0 else {
            // Alguma das faixas ainda está sendo lida: o teste começa sozinho quando as duas estiverem prontas.
            testWhenLoaded = true
            notice = L("O teste começa assim que as faixas terminarem de carregar.")
            return
        }
        testing = true
        let playingA = engine.isPlaying(.a)
        let placeA = Self.restart(engine.inputTime(.a), duration: engine.duration(.a))
        guard let tempoA = decks[0].tempo, let tempoB = decks[1].tempo else {
            notice = L("Sem grade de batidas em uma das faixas: as duas tocam sem casar.")
            engine.start(
                a: playingA ? nil : placeA,
                b: engine.isPlaying(.b) ? nil : Self.restart(engine.inputTime(.b), duration: engine.duration(.b)))
            return
        }
        let rateA = engine.rate(.a), rateB = engine.rate(.b)
        switch storedMode {
        case .mashup:
            // O deck A segue de onde está; o B entra no ponto que soa junto.
            let target = aligned(.b, to: placeA)
            if playingA {
                engine.seek(.b, to: target, whenOtherAt: placeA, ratio: rateB / rateA, play: true)
            } else {
                engine.start(a: placeA, b: target)
            }
        case .djMix:
            // O fim da faixa que sai com o começo da faixa que entra.
            let points = MixIdeas.mixPoints(
                cuesA: decks[0].cues, tempoA: tempoA, durationA: engine.duration(.a), cuesB: decks[1].cues, tempoB: tempoB)
            var target = MixMath.phaseLocked(
                near: points.b, timeA: points.a, tempoA: tempoA, rateA: rateA, tempoB: tempoB, rateB: rateB)
            if target < 0 { target += tempoA.beatInterval / rateA * rateB }
            engine.start(a: points.a, b: target)
        }
    }

    /// No fim da faixa, recomeça do zero.
    private static func restart(_ time: Double, duration: Double) -> Double {
        time >= duration - 0.05 ? 0 : time
    }

    /// O ponto do deck que soa junto com `time` do outro deck, trazido para dentro da faixa.
    private func aligned(_ deck: DeckID, to time: Double) -> Double {
        let other = deck.other
        guard let own = decks[deck.rawValue].tempo, let reference = decks[other.rawValue].tempo else { return 0 }
        let rate = engine.rate(deck), otherRate = engine.rate(other)
        let point = MixMath.alignedTime(timeA: time, tempoA: reference, rateA: otherRate, tempoB: own, rateB: rate)
        return MixMath.wrapped(point, rate: rate, masterBeat: reference.beatInterval / otherRate, duration: engine.duration(deck))
    }

    /// Leva só este deck para perto de `seconds`, no ponto em que as batidas continuam junto com as do outro.
    /// Se o outro deck não está tocando, ou falta a grade de um dos dois, vai para o ponto pedido e toca.
    private func seekLocked(_ deck: DeckID, near seconds: Double) {
        let other = deck.other
        guard engine.isPlaying(other), let own = decks[deck.rawValue].tempo, let reference = decks[other.rawValue].tempo else {
            engine.seek(deck, to: seconds)
            engine.play(deck)
            return
        }
        let rate = engine.rate(deck), otherRate = engine.rate(other)
        let otherTime = engine.inputTime(other)
        let beat = reference.beatInterval / otherRate * rate
        var target = MixMath.phaseLocked(
            near: seconds, timeA: otherTime, tempoA: reference, rateA: otherRate, tempoB: own, rateB: rate)
        if target < 0 { target += beat }
        if target > engine.duration(deck) - beat { target -= beat }
        engine.seek(deck, to: max(0, target), whenOtherAt: otherTime, ratio: rate / otherRate, play: true)
    }

    /// O botão de tocar de um deck só.
    func togglePlay(_ deck: DeckID) {
        guard engine.duration(deck) > 0 else { return }
        if engine.isPlaying(deck) {
            engine.pause(deck)
            // Quem pausa à mão não quer que o teste recomece sozinho quando a outra faixa carregar.
            testWhenLoaded = false
        } else if testing, engine.isPlaying(deck.other) {
            seekLocked(deck, near: engine.inputTime(deck))
        } else {
            // Um deck sozinho não é um teste das duas faixas.
            testing = false
            engine.play(deck)
        }
    }

    /// Clique na onda: toca a partir dali. Durante o teste, só este deck muda de lugar, sem perder a batida.
    func clickWave(_ deck: DeckID, at seconds: Double) {
        guard engine.duration(deck) > 0, seconds.isFinite else { return }
        let target = max(0, min(engine.duration(deck), seconds))
        if isTesting {
            seekLocked(deck, near: target)
        } else {
            engine.seek(deck, to: target)
            engine.play(deck)
        }
    }

    func selectCue(_ deck: DeckID, id: UUID?) {
        decks[deck.rawValue].selectedCueID = id
    }

    /// Clique num cue. No teste de mashup, as duas faixas vão para aquele ponto, casadas.
    func clickCue(_ deck: DeckID, id: UUID) {
        guard let cue = decks[deck.rawValue].cues.first(where: { $0.id == id }), engine.duration(deck) > 0 else { return }
        decks[deck.rawValue].selectedCueID = id
        guard isTesting else {
            engine.seek(deck, to: cue.time)
            return
        }
        guard storedMode == .mashup, decks[0].tempo != nil, decks[1].tempo != nil, engine.duration(deck.other) > 0 else {
            seekLocked(deck, near: cue.time)
            return
        }
        let partner = aligned(deck.other, to: cue.time)
        engine.start(a: deck == .a ? cue.time : partner, b: deck == .b ? cue.time : partner)
    }

    // MARK: - Loop

    /// Repete `beats` batidas a partir da batida em que o deck está. `nil` desliga.
    func setLoop(_ beats: Double?, for deck: DeckID) {
        let index = deck.rawValue
        guard let beats else {
            engine.setLoop(nil, for: deck)
            decks[index].loopBeats = nil
            return
        }
        guard engine.duration(deck) > 0 else { return }
        guard let tempo = decks[index].tempo else {
            notice = L("Esta faixa não tem grade de batidas para o loop.")
            return
        }
        guard let range = MixMath.loopRange(at: engine.time(deck), beats: beats, tempo: tempo, duration: engine.duration(deck)) else {
            notice = L("Não cabe um loop desse tamanho neste ponto da faixa.")
            return
        }
        notice = nil
        engine.setLoop(range, for: deck)
        decks[index].loopBeats = engine.loop(deck) == nil ? nil : beats
    }

    // MARK: - Cues

    func canEditCues(_ deck: DeckID) -> Bool {
        let state = decks[deck.rawValue]
        return state.track?.state == .ready && state.waveform != nil && state.message == nil
    }

    /// Marca um cue no ponto que está tocando (até 8 por faixa).
    func addCue(_ deck: DeckID) {
        let index = deck.rawValue
        guard canEditCues(deck), decks[index].cues.count < CueDetector.maxCues else { return }
        let time = cueTime(deck, near: engine.time(deck))
        if let existing = decks[index].cues.first(where: { abs($0.time - time) < 0.05 }) {
            decks[index].selectedCueID = existing.id
            return
        }
        let cue = CuePoint(time: time, name: "", isAutomatic: false)
        decks[index].cues.append(cue)
        decks[index].selectedCueID = cue.id
        saveCues(deck)
    }

    /// Traz o cue selecionado para o ponto que está tocando.
    func snapCue(_ deck: DeckID) {
        let index = deck.rawValue
        guard canEditCues(deck), let id = decks[index].selectedCueID,
              let position = decks[index].cues.firstIndex(where: { $0.id == id }) else { return }
        decks[index].cues[position].time = cueTime(deck, near: engine.time(deck))
        decks[index].cues[position].isAutomatic = false
        saveCues(deck)
    }

    func deleteCue(_ deck: DeckID, id: UUID) {
        let index = deck.rawValue
        guard canEditCues(deck) else { return }
        decks[index].cues.removeAll { $0.id == id }
        if decks[index].selectedCueID == id { decks[index].selectedCueID = nil }
        saveCues(deck)
    }

    /// Com grade de batidas, o cue gruda na batida mais próxima.
    private func cueTime(_ deck: DeckID, near seconds: Double) -> Double {
        let limit = engine.duration(deck) > 0 ? engine.duration(deck) : decks[deck.rawValue].analyzedSeconds
        let clamped = max(0, min(limit, seconds))
        guard let tempo = decks[deck.rawValue].tempo else { return clamped }
        return max(0, min(limit, tempo.nearestBeat(to: clamped)))
    }

    private func saveCues(_ deck: DeckID) {
        let index = deck.rawValue
        guard let track = decks[index].track else { return }
        decks[index].cues.sort { $0.time < $1.time }
        for position in decks[index].cues.indices { decks[index].cues[position].name = L("Cue \(position + 1)") }
        // Enquanto a energia de cada trecho é recalculada, vale a energia geral da faixa.
        decks[index].segmentEnergies = decks[index].cues.map { _ in track.energy ?? 1 }
        do {
            try tracks.replaceCues(decks[index].cues, segmentEnergies: decks[index].segmentEnergies, for: track.id)
        } catch {
            notice = L("Não consegui salvar os cues.")
        }
        // A mesma faixa pode estar nos dois decks.
        let other = deck.other.rawValue
        if decks[other].track?.id == track.id {
            decks[other].cues = decks[index].cues
            decks[other].segmentEnergies = decks[index].segmentEnergies
        }
        onChange(track.id)
        recomputeSegmentEnergies(deck)
    }

    private func recomputeSegmentEnergies(_ deck: DeckID) {
        let index = deck.rawValue
        energyTasks[index]?.cancel()
        energyTasks[index] = nil
        guard let track = decks[index].track, !decks[index].cues.isEmpty else { return }
        let snapshot = decks[index].cues
        let bpm = decks[index].tempo?.bpm
        let url = track.url
        let generation = generations[index]
        energyTasks[index] = Task { [weak self] in
            let energies: [Int]? = await Task.detached(priority: .utility) {
                guard let audio = try? AudioDecoder.decodeMono(url: url) else { return nil }
                return Analyzer.segmentEnergies(
                    samples: audio.samples, sampleRate: audio.sampleRate, bpm: bpm, cues: snapshot,
                    analyzedSeconds: Double(audio.samples.count) / audio.sampleRate)
            }.value
            guard let self, self.generations[index] == generation else { return }
            self.energyTasks[index] = nil
            guard let energies, self.decks[index].cues == snapshot else { return }
            self.decks[index].segmentEnergies = energies
            try? self.tracks.replaceCues(snapshot, segmentEnergies: energies, for: track.id)
        }
    }

    /// Os cues desta faixa foram mexidos em outra parte do app: os decks que a têm mostram o que ficou.
    func cuesChanged(trackID: Int64) {
        guard let analysis = try? tracks.analysis(for: trackID) else { return }
        for index in decks.indices where decks[index].track?.id == trackID {
            decks[index].cues = analysis.cues
            decks[index].segmentEnergies = analysis.segmentEnergies
            if let selected = decks[index].selectedCueID, !analysis.cues.contains(where: { $0.id == selected }) {
                decks[index].selectedCueID = nil
            }
        }
    }

    // MARK: - Guardar

    /// A faixa do deck B passa para o deck A, de onde está, e o deck B recebe a primeira ideia para ela.
    func moveBToA() {
        guard let track = decks[1].track else { return }
        let audio = engine.audio(.b)
        let place = engine.inputTime(.b)
        let wasPlaying = engine.isPlaying(.b)
        stop()
        notice = nil
        masterIsManual = false
        masterBPM = Self.validBPM(track.bpm)
        // O zoom é de cada deck, não da faixa: `empty` e `put` mantêm o de cada um.
        empty(.b)
        // Com o som já na memória, não é preciso ler o arquivo de novo.
        put(track, on: .a, semitones: 0, audio: audio, at: place, playing: wasPlaying && audio != nil)
        refreshIdeas(.loadFirst)
        onChange(nil)
    }

    /// Guarda o par dos decks em "Mashups favoritos".
    @discardableResult
    func saveMashup() -> Bool {
        guard let first = decks[0].track, let second = decks[1].track else {
            notice = L("Para salvar, é preciso uma faixa em cada deck.")
            return false
        }
        do {
            try mashups.save(
                trackA: first.id, trackB: second.id, shiftA: decks[0].semitones, shiftB: decks[1].semitones, masterBPM: masterBPM)
        } catch {
            notice = L("Não consegui salvar o mashup.")
            return false
        }
        notice = L("Mashup salvo nos favoritos.")
        onChange(nil)
        return true
    }

    /// Põe as duas faixas no fim da playlist, na ordem (quem já está nela não repete), e segue adiante:
    /// a faixa do deck B passa para o A e chegam ideias para a próxima.
    @discardableResult
    func saveToPlaylist(_ playlistID: Int64) -> Bool {
        guard let first = decks[0].track, let second = decks[1].track else {
            notice = L("Para salvar, é preciso uma faixa em cada deck.")
            return false
        }
        do {
            try playlists.add(trackIDs: [first.id, second.id], to: playlistID)
        } catch {
            notice = L("Não consegui salvar nessa playlist.")
            return false
        }
        if setPlaylistID != playlistID {
            // Outra playlist: é outro set.
            setPlaylistID = playlistID
            usedInSet = []
        }
        usedInSet.formUnion([first.id, second.id])
        moveBToA()
        notice = L("As duas faixas estão na playlist.")
        return true
    }

    /// Cria a playlist e salva as duas faixas nela. Devolve o id da playlist, ou `nil` se não deu.
    @discardableResult
    func saveToNewPlaylist(name: String, emoji: String) -> Int64? {
        guard decks[0].track != nil, decks[1].track != nil else {
            notice = L("Para salvar, é preciso uma faixa em cada deck.")
            return nil
        }
        guard let playlist = try? playlists.create(name: name, emoji: emoji) else {
            notice = L("Dê um nome para a playlist.")
            return nil
        }
        return saveToPlaylist(playlist.id) ? playlist.id : nil
    }

    // MARK: - A coleção mudou

    /// Chamado quando a coleção é relida: atualiza os dados das faixas dos decks e a lista de ideias.
    /// As faixas em `removed` (ou que não existem mais) saem dos decks.
    func collectionChanged(removed: Set<Int64> = []) {
        var arrived: Set<DeckID> = []
        for deck in DeckID.allCases {
            guard let current = decks[deck.rawValue].track else { continue }
            if !removed.contains(current.id), let fresh = try? tracks.track(id: current.id) {
                guard fresh != current else { continue }
                let index = deck.rawValue
                decks[index].track = fresh
                if fresh.state == .ready, current.state != .ready || decks[index].waveform == nil {
                    // A análise chegou agora (primeira vez ou "analisar de novo"): o deck mostra o resultado.
                    applyAnalysis(try? tracks.analysis(for: fresh.id), to: index)
                    arrived.insert(deck)
                } else if fresh.bpm != current.bpm {
                    decks[index].tempo = Self.grid((try? tracks.analysis(for: fresh.id))?.tempo, bpm: fresh.bpm)
                }
            } else {
                empty(deck)
                if deck == .a {
                    masterBPM = nil
                    masterIsManual = false
                }
            }
        }
        if !masterIsManual { masterBPM = Self.validBPM(decks[0].track?.bpm) }
        applyRates()
        // A âncora acabou de ser analisada e o deck B está vazio: é a hora de trazer a primeira ideia.
        refreshIdeas(arrived.contains(.a) && decks[1].track == nil ? .loadFirst : .keep)
    }
}
