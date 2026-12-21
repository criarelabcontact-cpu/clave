import ClaveLanguage
import AppKit
import ClaveEngine
import ClaveLibrary
import ClaveStems
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum AppTab: String, CaseIterable, Identifiable {
    case collection, decks, guide, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .collection: return L("Coleção")
        case .decks: return L("Decks")
        case .guide: return L("Guia")
        case .settings: return L("Ajustes")
        }
    }
}

/// O estado da janela: o que a tabela mostra, o que está selecionado e as ações do dono.
@MainActor
@Observable
final class AppModel {
    let trackStore: TrackStore
    let playlistStore: PlaylistStore
    let settings: SettingsStore
    let queue: AnalysisQueue
    let writer: TagWriteService
    let mashupStore: MashupStore
    let player = PlayerEngine()
    /// A aba Decks: os dois decks, as ideias e o teste das duas faixas juntas.
    var decks: DecksModel { decksStorage }
    @ObservationIgnored private var decksStorage: DecksModel!
    @ObservationIgnored private let stemService: StemService?
    private var storedStemsAutomatic = true

    private var storedTab = AppTab.collection
    /// Os mashups favoritos, do mais novo para o mais antigo.
    private(set) var mashups: [Mashup] = []
    /// Quantas faixas combinam com a faixa carregada (a contagem da lista "Combinam com a faixa").
    private(set) var dynamicCount = 0
    /// Os mashups selecionados na lista de favoritos.
    var mashupSelection: Set<Int64> = []
    /// O mashup cuja janela "Exportar faixas" está aberta.
    var mashupToExport: Mashup?
    /// As partes que o dono pediu para exportar (abre a janela de exportação de stems).
    var stemExport: StemExportRequest?
    /// A janela "Salvar na playlist" da aba Decks.
    var showSaveToPlaylist = false
    /// Os acordes da faixa carregada no painel.
    private(set) var chords: [ChordEvent] = []
    @ObservationIgnored private var choresStarted = false
    var selection: Set<Int64> = []
    var statusMessage: String?
    /// O cue marcado no painel da faixa.
    var selectedCueID: UUID?
    /// Playlist ou pasta sendo criada ou renomeada (abre a janelinha de nome e emoji).
    var playlistDraft: PlaylistDraft?
    /// Faixas esperando o dono confirmar a remoção da coleção.
    var pendingRemoval: Set<Int64> = []
    /// O painel "Dados da música", à direita da tabela.
    var showInfoPanel = false
    /// Faixas esperando o dono confirmar a gravação nos arquivos.
    var pendingWriteRequest: [Int64]?
    /// As faixas que não puderam ser gravadas na última gravação, com o motivo.
    var writeReport: [WriteOutcome]?
    /// Limpezas de tags sugeridas, esperando o dono escolher quais aplicar.
    var cleanupProposals: [CleanupProposal]?
    private(set) var isWriting = false
    /// A janela "Exportar para o rekordbox".
    var showRekordboxSheet = false
    /// O que vai no XML, calculado depois que o dono escolhe a coleção exportada do rekordbox.
    private(set) var rekordboxPreview: RekordboxExportSummary?
    private(set) var rekordboxXMLName: String?
    private(set) var rekordboxMessage: String?
    private(set) var rekordboxWarning: String?
    private(set) var rekordboxXMLDate: Date?
    /// O pedido de gravar os cues do Serato dentro dos arquivos, esperando a confirmação do dono.
    var pendingSeratoRequest = false
    /// O resultado da última ida ao Serato ou ao Traktor, mostrado num aviso.
    var otherDJMessage: String?
    private(set) var writeProgress: (done: Int, total: Int)?

    private(set) var sort: TrackSort = .addedAt
    private(set) var ascending = false
    private(set) var tracks: [Track] = []
    private(set) var counts = LibraryCounts()
    private(set) var playlistTree: [PlaylistNode] = []
    private(set) var genres: [String] = []
    private(set) var missingIDs: Set<Int64> = []
    private(set) var loadedTrackID: Int64?
    private(set) var isImporting = false

    // A faixa carregada no painel de cima.
    private(set) var loadedTrack: Track?
    private(set) var cues: [CuePoint] = []
    private(set) var segmentEnergies: [Int] = []
    private(set) var waveform: WaveformPeaks?
    private(set) var analyzedSeconds = 0.0
    /// Aviso no lugar da onda, quando a faixa não pode ser tocada.
    private(set) var panelMessage: String?

    private var storedFilter = TrackFilter()
    private var storedKeyDisplay: KeyDisplay
    private var storedAppearance: Appearance
    private var storedWriteSettings: WriteSettings
    private var storedExportSettings: ExportSettings
    @ObservationIgnored private var rekordboxLibrary: RekordboxLibrary?
    @ObservationIgnored private var exportCache: (tracks: [ExportTrack], playlists: [ExportPlaylist])?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var afterWriting: (() -> Void)?
    @ObservationIgnored private var seratoWork: Task<SeratoSummary, Never>?
    /// Pastas temporárias com versões ajustadas de mashups, apagadas quando a janela de exportação fecha.
    @ObservationIgnored private var mashupTemporaryFolders: [URL] = []
    private var reloadScheduled = false
    private var artworkCache: [Int64: NSImage] = [:]
    private var tracksWithoutArtwork: Set<Int64> = []
    private var loadedTempo: TempoResult?
    /// Áudio já decodificado da faixa carregada, para refazer a energia dos trechos sem ler o arquivo de novo.
    private var decodedAudio: (id: Int64, audio: DecodedAudio)?
    private var energyTask: Task<Void, Never>?
    private var keyMonitor: Any?
    @ObservationIgnored private var detectedCache: (id: Int64, values: DetectedValues)?

    static let dragPrefix = "clave-tracks:"

    /// `offlineAudio` monta o som dos decks sem alto-falante (testes). `stemService` troca o serviço de
    /// stems (testes); sem ele, o app procura o modelo de separação e monta o serviço se achar.
    init(databaseURL: URL, offlineAudio: Bool = false, stemService: StemService? = nil) throws {
        let db = try Database(url: databaseURL)
        trackStore = TrackStore(db: db)
        playlistStore = PlaylistStore(db: db)
        settings = SettingsStore(db: db)
        queue = AnalysisQueue(store: trackStore)
        writer = TagWriteService(store: trackStore, settings: settings)
        mashupStore = MashupStore(db: db)
        storedWriteSettings = settings.writeSettings
        storedExportSettings = settings.exportSettings
        storedKeyDisplay = settings.keyDisplay
        storedAppearance = settings.appearance
        player.volume = settings.volume
        let deckEngine = DeckEngine(offline: offlineAudio)
        deckEngine.masterVolume = settings.volume
        self.stemService = stemService ?? Self.makeStemService()
        storedStemsAutomatic = settings.stemsAutomatic
        decksStorage = DecksModel(
            tracks: trackStore, playlists: playlistStore, mashups: mashupStore, engine: deckEngine, stems: self.stemService
        ) { [weak self] changedCues in
            guard let self else { return }
            if let changedCues, changedCues == self.loadedTrackID {
                // Os cues da faixa do painel foram mexidos num deck.
                self.applyAnalysis(try? self.trackStore.analysis(for: changedCues))
                if let selected = self.selectedCueID, !self.cues.contains(where: { $0.id == selected }) { self.selectedCueID = nil }
            }
            self.reload()
        }
        decksStorage.stemsAutomatic = storedStemsAutomatic
        reload()
        listenToQueue()
        installSpaceBarShortcut()
        Task { [queue] in try? await queue.resumePending() }
        // Sobras de uma gravação interrompida (app fechado à força) saem na abertura seguinte.
        Task.detached(priority: .utility) { [writer] in
            writer.removeLeftovers()
            OggAudio.removeStaleTemporaries()
            MashupExport.removeStaleTemporaries()
            StemCache.removeStale()
        }
    }

    // MARK: - Stems

    /// Onde está o modelo de separação: o caminho dado em CLAVE_STEMS_MODEL (para testar) ou dentro do app.
    static func stemModelPackage() -> URL? {
        var candidates: [URL] = []
        if let path = ProcessInfo.processInfo.environment["CLAVE_STEMS_MODEL"], !path.isEmpty {
            candidates.append(URL(fileURLWithPath: path))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent(CoreMLStemModel.packageName))
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Manifest.json").path) }
    }

    /// O serviço de stems, se o modelo de separação estiver instalado. A pasta temporária só é criada aí.
    private static func makeStemService() -> StemService? {
        guard let package = stemModelPackage() else { return nil }
        return StemService(cache: StemCache()) {
            try await CoreMLStemModel.load(package: package, preparedIn: CoreMLStemModel.sharedPreparedFolder)
        }
    }

    /// `true` quando o app tem como separar stems (o modelo está instalado).
    var hasStems: Bool { stemService != nil }

    /// Separar os stems sozinho quando uma faixa entra num deck.
    var stemsAutomatic: Bool {
        get { storedStemsAutomatic }
        set {
            guard newValue != storedStemsAutomatic else { return }
            storedStemsAutomatic = newValue
            settings.stemsAutomatic = newValue
            decks.stemsAutomatic = newValue
        }
    }

    /// O app está fechando: para as separações e apaga a pasta temporária dos stems.
    func shutDownStems() {
        stemService?.shutDown()
    }

    /// As partes pedidas da faixa de um deck, gravadas em WAV dentro da pasta temporária dos stems (que
    /// some quando o app fecha). Para guardar de vez, a janela de exportação salva cópias numa pasta.
    func stemFiles(_ request: StemExportRequest) async throws -> [URL] {
        guard let service = stemService, let track = decks.state(request.deck).track,
              let audio = decks.engine.audio(request.deck), let stems = decks.engine.stems(request.deck)
        else { throw MashupExportError.failed(StemExport.notReadyText) }
        let folder = service.cache.folder
        let kinds = request.kinds
        return try await Task.detached(priority: .userInitiated) {
            try StemExport.render(kinds, track: track, audio: audio, stems: stems, in: folder)
        }.value
    }

    // MARK: - Abas

    var tab: AppTab {
        get { storedTab }
        set {
            guard newValue != storedTab else { return }
            // Cada aba tem o seu som: ao trocar, o da outra para.
            if storedTab == .decks { decks.stop() }
            if newValue == .decks { player.pause() }
            storedTab = newValue
            refreshDynamic()
        }
    }

    /// Dois cliques numa faixa da tabela: na aba Decks ela vai para o deck A; nas outras, para o painel.
    func activate(trackID: Int64, autoplay: Bool = true) {
        if storedTab == .decks {
            decks.loadAnchor(trackID: trackID)
        } else {
            load(trackID: trackID, autoplay: autoplay)
        }
    }

    var mashupCount: Int { mashups.count }

    /// Dois cliques num mashup salvo: as duas faixas voltam para os decks.
    func openMashup(_ mashup: Mashup) {
        tab = .decks
        decks.loadPair(mashup)
    }

    /// A nota de um mashup, de 1 a 5. Clicar na mesma nota de novo tira a nota.
    func setMashupRating(_ rating: Int, for mashup: Mashup) {
        try? mashupStore.setRating(rating == mashup.rating ? 0 : rating, for: mashup.id)
        reload()
    }

    func removeMashups(_ ids: Set<Int64>) {
        try? mashupStore.remove(ids: Array(ids))
        mashupSelection.subtract(ids)
        reload()
    }

    /// Trabalhos de fundo que começam quando a janela abre: completar os acordes das faixas analisadas
    /// antes de o app saber achá-los. Só lê os arquivos de música.
    func startBackgroundChores() {
        guard !choresStarted else { return }
        choresStarted = true
        Task.detached(priority: .utility) { [trackStore, weak self] in
            ChordBackfill.run(store: trackStore, onProgress: { _ in
                Task { @MainActor in self?.scheduleReload() }
            })
        }
    }

    /// A faixa que serve de referência para "Combinam com a faixa": a do deck A na aba Decks, a do painel nas outras.
    private var dynamicReference: DynamicReference? {
        let deckTrack = decks.state(.a).track
        guard let track = storedTab == .decks ? deckTrack ?? loadedTrack : loadedTrack ?? deckTrack,
              let key = track.key else { return nil }
        return DynamicReference(trackID: track.id, key: key, energy: track.energy)
    }

    /// A faixa de referência mudou: refaz a contagem e, se a lista estiver na tela, a lista.
    private func refreshDynamic() {
        if storedFilter.list == .dynamic {
            reload()
        } else {
            dynamicCount = (try? trackStore.dynamicCount(dynamicReference)) ?? 0
        }
    }

    // MARK: - Filtro, ordenação e ajustes

    var filter: TrackFilter {
        get { storedFilter }
        set {
            guard newValue != storedFilter else { return }
            let wasPlaylist = isPlaylist(storedFilter.list)
            storedFilter = newValue
            // Dentro de uma playlist a ordem natural é a da própria playlist.
            if isPlaylist(newValue.list), !wasPlaylist || sort == .playlistPosition {
                sort = .playlistPosition
                ascending = true
            } else if !isPlaylist(newValue.list), sort == .playlistPosition {
                sort = .addedAt
                ascending = false
            }
            reload()
        }
    }

    /// A lista escolhida na barra lateral. Pastas não mostram faixas, então clicar numa pasta não muda nada.
    var sidebarSelection: LibraryList? {
        get { storedFilter.list }
        set {
            guard let newValue else { return }
            if case .playlist(let id) = newValue, playlist(id: id)?.isFolder == true { return }
            filter.list = newValue
        }
    }

    var keyDisplay: KeyDisplay {
        get { storedKeyDisplay }
        set {
            guard newValue != storedKeyDisplay else { return }
            storedKeyDisplay = newValue
            settings.keyDisplay = newValue
            // A notação também vale para o que é gravado nos arquivos.
            markFilesOutOfDate()
        }
    }

    /// Como os resultados são gravados nos arquivos.
    var writeSettings: WriteSettings {
        get { storedWriteSettings }
        set {
            guard newValue != storedWriteSettings else { return }
            storedWriteSettings = newValue
            settings.writeSettings = newValue
            markFilesOutOfDate()
        }
    }

    /// Mudou o jeito de gravar: os arquivos das faixas analisadas voltam para a lista "A gravar".
    private func markFilesOutOfDate() {
        try? trackStore.markAnalysedPending()
        reload()
    }

    var appearance: Appearance {
        get { storedAppearance }
        set {
            storedAppearance = newValue
            settings.appearance = newValue
        }
    }

    var colorScheme: ColorScheme? {
        switch storedAppearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var isShowingPlaylist: Bool { isPlaylist(storedFilter.list) }

    func setSort(_ newSort: TrackSort, ascending newAscending: Bool) {
        guard newSort != sort || newAscending != ascending else { return }
        sort = newSort
        ascending = newAscending
        reload()
    }

    func resetFilters() {
        var cleared = storedFilter
        cleared.keys = []
        cleared.bpmRange = nil
        cleared.energies = []
        cleared.genres = []
        filter = cleared
    }

    // MARK: - Ler a coleção

    func reload() {
        do {
            let reference = dynamicReference
            if storedFilter.reference != reference { storedFilter.reference = reference }
            dynamicCount = try trackStore.dynamicCount(reference)
            mashups = try mashupStore.all()
            mashupSelection.formIntersection(Set(mashups.map(\.id)))
            tracks = try trackStore.tracks(storedFilter, sort: sort, ascending: ascending)
            counts = try trackStore.counts()
            playlistTree = try playlistStore.tree()
            genres = try trackStore.genres()
            missingIDs = Set(tracks.filter { !FileManager.default.fileExists(atPath: $0.path) }.map(\.id))
            selection.formIntersection(Set(tracks.map(\.id)))
            detectedCache = nil
            refreshLoadedTrack()
            decks.collectionChanged()
        } catch {
            statusMessage = L("Não consegui ler a coleção: \(error.localizedDescription)")
        }
    }

    func isMissing(_ track: Track) -> Bool {
        missingIDs.contains(track.id)
    }

    var listTitle: String {
        switch storedFilter.list {
        case .all: return L("Todas")
        case .queue: return L("Fila de análise")
        case .recent: return L("Recentes")
        case .needsImprovement: return L("A melhorar")
        case .pendingWrite: return L("A gravar nos arquivos")
        case .mashups: return L("Mashups favoritos")
        case .dynamic: return L("Combinam com a faixa")
        case .playlist(let id):
            guard let playlist = playlist(id: id) else { return L("Playlist") }
            return playlist.emoji.isEmpty ? playlist.name : "\(playlist.emoji) \(playlist.name)"
        }
    }

    /// Todas as playlists (sem as pastas), com o caminho das pastas no nome.
    var flatPlaylists: [(id: Int64, title: String)] {
        var result: [(Int64, String)] = []
        func walk(_ nodes: [PlaylistNode], prefix: String) {
            for node in nodes {
                let name = node.playlist.emoji.isEmpty ? node.playlist.name : "\(node.playlist.emoji) \(node.playlist.name)"
                if let children = node.children {
                    walk(children, prefix: prefix + node.playlist.name + " › ")
                } else {
                    result.append((node.id, prefix + name))
                }
            }
        }
        walk(playlistTree, prefix: "")
        return result
    }

    var folders: [(id: Int64, title: String)] {
        var result: [(Int64, String)] = []
        func walk(_ nodes: [PlaylistNode], prefix: String) {
            for node in nodes where node.children != nil {
                result.append((node.id, prefix + node.playlist.name))
                walk(node.children ?? [], prefix: prefix + node.playlist.name + " › ")
            }
        }
        walk(playlistTree, prefix: "")
        return result
    }

    func playlist(id: Int64) -> Playlist? {
        func find(_ nodes: [PlaylistNode]) -> Playlist? {
            for node in nodes {
                if node.id == id { return node.playlist }
                if let found = find(node.children ?? []) { return found }
            }
            return nil
        }
        return find(playlistTree)
    }

    func artwork(for trackID: Int64) -> NSImage? {
        if let cached = artworkCache[trackID] { return cached }
        if tracksWithoutArtwork.contains(trackID) { return nil }
        if let data = try? trackStore.artwork(for: trackID), let image = NSImage(data: data) {
            artworkCache[trackID] = image
            return image
        }
        tracksWithoutArtwork.insert(trackID)
        return nil
    }

    // MARK: - Adicionar músicas

    func chooseFilesToAdd() {
        let panel = NSOpenPanel()
        panel.title = L("Adicionar músicas")
        panel.prompt = L("Adicionar")
        panel.message = L("Escolha arquivos de áudio ou pastas inteiras.")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .folder]
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await importURLs(urls) }
    }

    func importURLs(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let summary = try await Importer.importFiles(urls, into: trackStore)
            await queue.enqueue(summary.added)
            reload()
            statusMessage = Self.describe(summary)
        } catch {
            statusMessage = L("Não consegui adicionar as músicas: \(error.localizedDescription)")
        }
    }

    static func describe(_ summary: ImportSummary) -> String {
        var parts: [String] = []
        switch summary.added.count {
        case 0: parts.append(L("Nenhuma faixa nova"))
        case 1: parts.append(L("1 faixa adicionada"))
        default: parts.append(L("\(summary.added.count) faixas adicionadas"))
        }
        if summary.duplicates == 1 { parts.append(L("1 já estava na coleção")) }
        if summary.duplicates > 1 { parts.append(L("\(summary.duplicates) já estavam na coleção")) }
        if summary.ignored == 1 { parts.append(L("1 arquivo ignorado por não ser áudio")) }
        if summary.ignored > 1 { parts.append(L("\(summary.ignored) arquivos ignorados por não serem áudio")) }
        return parts.joined(separator: " · ") + "."
    }

    // MARK: - Ações sobre faixas

    /// Dois cliques numa linha: carrega a faixa no painel e começa a tocar.
    func load(trackID: Int64, autoplay: Bool = true) {
        guard let track = try? trackStore.track(id: trackID) else { return }
        energyTask?.cancel()
        loadedTrackID = trackID
        loadedTrack = track
        selectedCueID = nil
        applyAnalysis(try? trackStore.analysis(for: trackID))
        do {
            guard FileManager.default.fileExists(atPath: track.path) else { throw CocoaError(.fileNoSuchFile) }
            try player.load(url: track.url)
            panelMessage = nil
            if autoplay { player.play() }
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            player.unload()
            panelMessage = L("Arquivo não encontrado.")
        } catch {
            player.unload()
            panelMessage = L("Não consegui abrir este arquivo de áudio.")
        }
        refreshDynamic()
    }

    func loadNextTrack() { loadNeighbor(offset: 1) }
    func loadPreviousTrack() { loadNeighbor(offset: -1) }

    private func loadNeighbor(offset: Int) {
        // Na aba Decks o painel da coleção está escondido: não pode começar a tocar por um atalho.
        guard storedTab != .decks, !tracks.isEmpty else { return }
        let current = loadedTrackID.flatMap { id in tracks.firstIndex { $0.id == id } }
        let index = current.map { $0 + offset } ?? (offset > 0 ? 0 : tracks.count - 1)
        guard tracks.indices.contains(index) else { return }
        selection = [tracks[index].id]
        load(trackID: tracks[index].id, autoplay: player.isPlaying || current == nil)
    }

    func setVolume(_ volume: Double) {
        player.volume = volume
        decks.engine.masterVolume = volume
        settings.volume = volume
    }

    private func applyAnalysis(_ analysis: TrackAnalysis?) {
        cues = analysis?.cues ?? []
        segmentEnergies = analysis?.segmentEnergies ?? []
        waveform = analysis?.waveform
        analyzedSeconds = analysis?.analyzedSeconds ?? 0
        loadedTempo = analysis?.tempo
        chords = analysis?.chords ?? []
    }

    /// Mantém o painel em dia quando a coleção muda (por exemplo, quando a análise da faixa termina).
    private func refreshLoadedTrack() {
        guard let id = loadedTrackID else { return }
        guard let track = try? trackStore.track(id: id) else {
            unloadTrack()
            return
        }
        let wasReady = loadedTrack?.state == .ready
        loadedTrack = track
        // A análise chegou agora (primeira vez ou "analisar de novo"): o painel passa a mostrar o resultado novo.
        if track.state == .ready, waveform == nil || !wasReady {
            applyAnalysis(try? trackStore.analysis(for: id))
            if let selected = selectedCueID, !cues.contains(where: { $0.id == selected }) { selectedCueID = nil }
        }
    }

    private func unloadTrack() {
        energyTask?.cancel()
        player.unload()
        loadedTrackID = nil
        loadedTrack = nil
        selectedCueID = nil
        panelMessage = nil
        decodedAudio = nil
        applyAnalysis(nil)
        refreshDynamic()
    }

    // MARK: - Cues

    var canEditCues: Bool {
        loadedTrack?.state == .ready && waveform != nil && panelMessage == nil
    }

    /// Marca um cue no ponto que está tocando. Não faz nada se a faixa já tem 8.
    func addCueAtPlayhead() {
        guard canEditCues, cues.count < CueDetector.maxCues else { return }
        let time = cueTime(near: player.currentTime, snapToGrid: true)
        if let existing = cues.first(where: { abs($0.time - time) < 0.05 }) {
            selectedCueID = existing.id
            return
        }
        let cue = CuePoint(time: time, name: "", isAutomatic: false)
        cues.append(cue)
        selectedCueID = cue.id
        saveCues()
    }

    /// Traz o cue selecionado para o ponto que está tocando.
    func snapSelectedCueToPlayhead() {
        guard let id = selectedCueID else { return }
        moveCue(id: id, to: player.currentTime, snapToGrid: true)
    }

    func moveCue(id: UUID, to seconds: Double, snapToGrid: Bool) {
        guard canEditCues, let index = cues.firstIndex(where: { $0.id == id }) else { return }
        cues[index].time = cueTime(near: seconds, snapToGrid: snapToGrid)
        cues[index].isAutomatic = false
        selectedCueID = id
        saveCues()
    }

    func deleteCue(id: UUID) {
        guard canEditCues else { return }
        cues.removeAll { $0.id == id }
        if selectedCueID == id { selectedCueID = nil }
        saveCues()
    }

    func jumpToNextCue() {
        guard let next = cues.first(where: { $0.time > player.currentTime + 0.05 }) else { return }
        selectedCueID = next.id
        player.seek(to: next.time)
    }

    func jumpToPreviousCue() {
        // Tocando, o primeiro toque volta ao começo do trecho; logo depois, vai para o cue de antes.
        let margin = player.isPlaying ? 1.0 : 0.05
        guard let previous = cues.last(where: { $0.time < player.currentTime - margin }) ?? cues.first else { return }
        selectedCueID = previous.id
        player.seek(to: previous.time)
    }

    /// Com grade de batidas, o cue gruda na batida mais próxima.
    private func cueTime(near seconds: Double, snapToGrid: Bool) -> Double {
        // O cue pode ficar em qualquer ponto do arquivo, mesmo depois do trecho que a análise leu.
        let limit = player.duration > 0 ? player.duration : analyzedSeconds
        let clamped = max(0, min(limit, seconds))
        guard snapToGrid, let tempo = loadedTempo else { return clamped }
        return max(0, min(limit, tempo.nearestBeat(to: clamped)))
    }

    private func saveCues() {
        guard let id = loadedTrackID else { return }
        cues.sort { $0.time < $1.time }
        for index in cues.indices { cues[index].name = L("Cue \(index + 1)") }
        // Enquanto a energia de cada trecho é recalculada, vale a energia geral da faixa.
        segmentEnergies = cues.map { _ in loadedTrack?.energy ?? 1 }
        do {
            try trackStore.replaceCues(cues, segmentEnergies: segmentEnergies, for: id)
        } catch {
            statusMessage = L("Não consegui salvar os cues.")
        }
        decks.cuesChanged(trackID: id)
        reload()
        recomputeSegmentEnergies(for: id)
    }

    private func recomputeSegmentEnergies(for id: Int64) {
        energyTask?.cancel()
        guard let track = loadedTrack, !cues.isEmpty else { return }
        let snapshot = cues
        let bpm = loadedTempo?.bpm
        let cached = decodedAudio?.id == id ? decodedAudio?.audio : nil
        let url = track.url
        energyTask = Task { [weak self] in
            let result: (audio: DecodedAudio, energies: [Int])? = await Task.detached(priority: .utility) {
                guard let audio = cached ?? (try? AudioDecoder.decodeMono(url: url)) else { return nil }
                let energies = Analyzer.segmentEnergies(
                    samples: audio.samples, sampleRate: audio.sampleRate, bpm: bpm, cues: snapshot,
                    analyzedSeconds: Double(audio.samples.count) / audio.sampleRate)
                return (audio, energies)
            }.value
            guard let self, !Task.isCancelled, let result, self.loadedTrackID == id, self.cues == snapshot else { return }
            self.decodedAudio = (id, result.audio)
            self.segmentEnergies = result.energies
            try? self.trackStore.replaceCues(self.cues, segmentEnergies: result.energies, for: id)
        }
    }

    /// Barra de espaço toca e pausa, menos quando o dono está digitando num campo de texto.
    private func installSpaceBarShortcut() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSTextView) else { return event }
            return MainActor.assumeIsolated {
                guard let self else { return event }
                if self.storedTab == .decks {
                    // Na aba Decks, a barra de espaço testa e para as duas faixas.
                    guard self.decks.state(.a).track != nil else { return event }
                    self.decks.toggleTest()
                    return nil
                }
                guard self.player.hasTrack else { return event }
                self.player.toggle()
                return nil
            }
        }
    }

    func reanalyze(_ ids: Set<Int64>) {
        guard !isWriting else {
            statusMessage = L("Espere a gravação terminar para analisar de novo.")
            return
        }
        for id in ids { try? trackStore.setState(.queued, for: id) }
        let list = Array(ids)
        Task { await queue.enqueue(list) }
        reload()
    }

    func removeFromCollection(_ ids: Set<Int64>) {
        do {
            try trackStore.remove(ids: Array(ids))
            decks.collectionChanged(removed: ids)
            if let loaded = loadedTrackID, ids.contains(loaded) { unloadTrack() }
            for id in ids { artworkCache[id] = nil }
            reload()
        } catch {
            statusMessage = L("Não consegui remover: \(error.localizedDescription)")
        }
    }

    func setRating(_ rating: Int, for track: Track) {
        try? trackStore.setRating(rating == track.rating ? 0 : rating, for: track.id)
        reload()
    }

    func revealInFinder(_ ids: Set<Int64>) {
        let urls = tracks.filter { ids.contains($0.id) && !missingIDs.contains($0.id) }.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// O que vai junto quando uma linha é arrastada: a seleção inteira, se a linha fizer parte dela.
    func dragPayload(for track: Track) -> String {
        let ids = selection.contains(track.id) ? tracks.filter { selection.contains($0.id) }.map(\.id) : [track.id]
        return Self.dragPrefix + ids.map(String.init).joined(separator: ",")
    }

    static func trackIDs(fromDragPayload payload: String) -> [Int64] {
        guard payload.hasPrefix(dragPrefix) else { return [] }
        return payload.dropFirst(dragPrefix.count).split(separator: ",").compactMap { Int64($0) }
    }

    // MARK: - Dados da música

    /// O que a análise achou, para o botão "voltar ao detectado".
    struct DetectedValues: Equatable {
        var key: MusicalKey?
        var bpm: Double?
        var energy: Int?
    }

    /// As faixas marcadas na tabela, na ordem em que aparecem.
    var selectedTracks: [Track] {
        tracks.filter { selection.contains($0.id) }
    }

    /// Aplica a edição a todas as faixas selecionadas.
    /// Aplica a edição às faixas dadas (as que o painel estava mostrando) ou, sem elas, às selecionadas.
    func applyEdit(_ edit: TrackEdit, to target: [Int64]? = nil) {
        let ids = target ?? selectedTracks.map(\.id)
        guard !ids.isEmpty, !edit.isEmpty else { return }
        // Uma edição feita enquanto a faixa é gravada sairia da lista "a gravar" sem ir para o arquivo.
        guard !isWriting else {
            statusMessage = L("Espere a gravação terminar para editar.")
            return
        }
        do {
            try trackStore.edit(ids: ids, edit)
            reload()
        } catch {
            statusMessage = L("Não consegui salvar a edição: \(error.localizedDescription)")
        }
    }

    func resetToDetected(_ field: TrackField, for target: [Int64]? = nil) {
        var edit = TrackEdit()
        edit.resetToDetected = [field]
        applyEdit(edit, to: target)
    }

    func detectedValues(for id: Int64) -> DetectedValues {
        if let cached = detectedCache, cached.id == id { return cached.values }
        let analysis = try? trackStore.analysis(for: id)
        let values = DetectedValues(key: analysis?.key?.key, bpm: analysis?.tempo?.bpm, energy: analysis?.energy)
        detectedCache = (id, values)
        return values
    }

    // MARK: - Gravar nos arquivos

    /// Pede a confirmação do dono para gravar as faixas dadas. Nada é alterado aqui.
    func requestWrite(_ ids: Set<Int64>) {
        guard !isWriting else { return }
        let ordered = tracks.filter { ids.contains($0.id) }.map(\.id)
        guard !ordered.isEmpty else {
            statusMessage = L("Selecione as faixas que quer gravar.")
            return
        }
        pendingWriteRequest = ordered
    }

    /// Pede a confirmação para gravar tudo o que está na lista "A gravar nos arquivos".
    func requestWriteAllPending() {
        guard !isWriting else { return }
        let ids = (try? trackStore.pendingWriteIDs()) ?? []
        guard !ids.isEmpty else {
            statusMessage = L("Não há nada a gravar: os arquivos estão em dia.")
            return
        }
        pendingWriteRequest = ids
    }

    func cancelWriteRequest() {
        pendingWriteRequest = nil
    }

    /// O botão "Gravar" da confirmação. As faixas são tomadas aqui, na hora: o aviso fecha logo depois
    /// do clique, e esse fechamento não pode desfazer o pedido.
    @discardableResult
    func startWrite() -> Task<Void, Never>? {
        guard let ids = takeWriteRequest() else { return nil }
        let task = Task { await self.write(ids) }
        writeTask = task
        return task
    }

    private func takeWriteRequest() -> [Int64]? {
        guard let ids = pendingWriteRequest, !isWriting else { return nil }
        pendingWriteRequest = nil
        isWriting = true
        writeProgress = (0, ids.count)
        return ids
    }

    /// Para depois da faixa que está sendo gravada.
    func stopWrite() {
        writeTask?.cancel()
        seratoWork?.cancel()
    }

    /// Chamado quando o dono manda fechar o app. `true` = há uma faixa sendo gravada: o app espera essa
    /// faixa terminar (as outras ficam para depois) e então `done` é chamado. Assim não sobra cópia de
    /// conferência pela metade na pasta da música.
    func finishWritingBeforeQuit(_ done: @escaping () -> Void) -> Bool {
        guard isWriting else { return false }
        afterWriting = done
        stopWrite()
        return true
    }

    /// Grava as faixas confirmadas, uma por vez, e conta o que aconteceu.
    func confirmWrite() async {
        guard let ids = takeWriteRequest() else { return }
        await write(ids)
    }

    private func write(_ ids: [Int64]) async {
        let outcomes = await writer.write(ids: ids) { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.isWriting else { return }
                self.writeProgress = (done, total)
            }
        }
        isWriting = false
        writeProgress = nil
        writeTask = nil
        for id in ids {
            artworkCache[id] = nil
            tracksWithoutArtwork.remove(id)
        }
        reload()
        statusMessage = Self.describe(outcomes, requested: ids.count)
        let failures = outcomes.filter { if case .failed = $0.result { return true } else { return false } }
        writeReport = failures.isEmpty ? nil : failures
        let done = afterWriting
        afterWriting = nil
        done?()
    }

    static func describe(_ outcomes: [WriteOutcome], requested: Int) -> String {
        let written = outcomes.filter { $0.result == .written }.count
        let unchanged = outcomes.filter { $0.result == .unchanged }.count
        let failed = outcomes.count - written - unchanged
        var parts: [String] = []
        if written > 0 { parts.append(written == 1 ? L("1 arquivo gravado") : L("\(written) arquivos gravados")) }
        if unchanged > 0 { parts.append(unchanged == 1 ? L("1 já estava em dia") : L("\(unchanged) já estavam em dia")) }
        if failed > 0 { parts.append(failed == 1 ? L("1 não foi gravado") : L("\(failed) não foram gravados")) }
        if outcomes.count < requested { parts.append(L("gravação interrompida")) }
        return parts.isEmpty ? L("Nada foi gravado.") : parts.joined(separator: " · ") + "."
    }

    /// Uma capa de exemplo para a prévia dos Ajustes: a da faixa carregada, ou a da primeira da tabela que tiver.
    var previewArtwork: Data? {
        let candidates = [loadedTrackID].compactMap { $0 } + tracks.prefix(30).map(\.id)
        for id in candidates {
            if let data = try? trackStore.artwork(for: id) { return data }
        }
        return nil
    }

    // MARK: - Exportar para o rekordbox

    /// O que levar para os outros programas de DJ.
    var exportSettings: ExportSettings {
        get { storedExportSettings }
        set {
            guard newValue != storedExportSettings else { return }
            storedExportSettings = newValue
            settings.exportSettings = newValue
            refreshRekordboxPreview()
        }
    }

    /// Abre a janela de exportação. O XML escolhido da última vez é lido de novo do disco a cada abertura:
    /// o dono pode ter exportado outra vez por cima do mesmo arquivo, e é por ele que o Clave sabe quais
    /// faixas já têm cue no rekordbox.
    func openRekordboxSheet() {
        exportCache = nil
        rekordboxMessage = nil
        showRekordboxSheet = true
        // "Substituir os cues" vale só para aquela vez: a janela sempre abre com a opção desligada.
        if storedExportSettings.rekordbox.replaceExistingCues {
            storedExportSettings.rekordbox.replaceExistingCues = false
            settings.exportSettings = storedExportSettings
        }
        let remembered = storedExportSettings.rekordboxXMLPath
        guard !remembered.isEmpty else {
            clearRekordboxLibrary()
            return
        }
        guard FileManager.default.fileExists(atPath: remembered) else {
            clearRekordboxLibrary()
            rekordboxMessage = L("O XML escolhido da última vez não está mais no lugar. Exporte a coleção de novo pelo rekordbox e escolha o arquivo.")
            return
        }
        loadRekordboxXML(URL(fileURLWithPath: remembered))
    }

    private func clearRekordboxLibrary() {
        rekordboxLibrary = nil
        rekordboxXMLName = nil
        rekordboxXMLDate = nil
        rekordboxWarning = nil
        rekordboxPreview = nil
    }

    func chooseRekordboxXML() {
        let panel = NSOpenPanel()
        panel.title = L("Coleção exportada do rekordbox")
        panel.prompt = L("Escolher")
        panel.message = L("Escolha o arquivo XML que você exportou pelo rekordbox.")
        panel.allowedContentTypes = [.xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadRekordboxXML(url)
    }

    /// Lê a coleção que o dono exportou do rekordbox. O arquivo só é lido; nunca é alterado.
    func loadRekordboxXML(_ url: URL) {
        do {
            let library = try RekordboxLibrary(data: try Data(contentsOf: url))
            rekordboxLibrary = library
            rekordboxXMLName = url.lastPathComponent
            rekordboxXMLDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            rekordboxMessage = nil
            if storedExportSettings.rekordboxXMLPath != url.path {
                storedExportSettings.rekordboxXMLPath = url.path
                settings.exportSettings = storedExportSettings
            }
            // Avisos: coleção vazia, ou XML mais antigo que o último arquivo que o Clave gerou.
            if library.tracks.isEmpty {
                rekordboxWarning = L("Este XML não tem nenhuma faixa. Confira se é a coleção inteira exportada pelo rekordbox: sem ela o Clave não sabe quais faixas já têm cues lá.")
            } else if let date = rekordboxXMLDate, storedExportSettings.lastRekordboxExport > 0,
                      date.timeIntervalSince1970 < storedExportSettings.lastRekordboxExport {
                rekordboxWarning = L("Este XML foi exportado do rekordbox antes da última vez que você gerou o arquivo do Clave. Se depois disso você importou ou mexeu em cues no rekordbox, exporte a coleção de novo antes de continuar, senão esses cues podem ser trocados.")
            } else {
                rekordboxWarning = nil
            }
            exportCache = nil
            refreshRekordboxPreview()
        } catch RekordboxError.notRekordboxXML {
            clearRekordboxLibrary()
            rekordboxMessage = L("Este arquivo não é uma coleção exportada pelo rekordbox. No rekordbox, use Arquivo → Exportar coleção em formato xml e escolha aqui o arquivo que ele salvar.")
        } catch RekordboxError.madeByClave {
            clearRekordboxLibrary()
            rekordboxMessage = L("Este arquivo foi gerado pelo Clave. Escolha o XML que você exportou pelo rekordbox (Arquivo → Exportar coleção em formato xml).")
        } catch {
            clearRekordboxLibrary()
            rekordboxMessage = L("Não consegui abrir o arquivo: \(error.localizedDescription)")
        }
    }

    /// As faixas, os cues e as playlists do Clave, lidos uma vez por abertura da janela.
    private func exportData() -> (tracks: [ExportTrack], playlists: [ExportPlaylist])? {
        if let exportCache { return exportCache }
        guard let tracks = try? ExportData.tracks(trackStore),
              let playlists = try? ExportData.playlists(playlistStore, trackStore) else {
            rekordboxMessage = L("Não consegui ler a coleção do Clave para montar o arquivo.")
            return nil
        }
        exportCache = (tracks, playlists)
        return exportCache
    }

    private func rekordboxResult() -> (xml: Data, summary: RekordboxExportSummary)? {
        guard let library = rekordboxLibrary, let data = exportData() else { return nil }
        return RekordboxExport.make(
            library: library, tracks: data.tracks, playlists: data.playlists,
            options: storedExportSettings.rekordbox, display: storedKeyDisplay)
    }

    private func refreshRekordboxPreview() {
        rekordboxPreview = rekordboxResult()?.summary
    }

    func chooseWhereToSaveRekordboxXML() {
        let panel = NSSavePanel()
        panel.title = L("Salvar o XML para o rekordbox")
        panel.prompt = L("Salvar")
        panel.nameFieldStringValue = L("Clave para rekordbox.xml")
        panel.allowedContentTypes = [.xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeRekordboxXML(to: url)
    }

    /// `true` quando os dois caminhos dão no mesmo arquivo (no disco do Mac, "A.xml" e "a.xml" são o mesmo).
    private static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let first = a.standardizedFileURL.resolvingSymlinksInPath(), second = b.standardizedFileURL.resolvingSymlinksInPath()
        if first.path.precomposedStringWithCanonicalMapping.lowercased() == second.path.precomposedStringWithCanonicalMapping.lowercased() { return true }
        let ids = [first, second].map { try? $0.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        if let x = ids[0] ?? nil, let y = ids[1] ?? nil { return x.isEqual(y) }
        return false
    }

    /// Salva o XML que o dono vai importar no rekordbox. Nada é alterado no rekordbox.
    @discardableResult
    func writeRekordboxXML(to url: URL) -> Bool {
        // O XML do dono é lido de novo agora: ele pode ter sido exportado outra vez desde que a janela abriu.
        let remembered = storedExportSettings.rekordboxXMLPath
        if rekordboxLibrary != nil, !remembered.isEmpty {
            guard FileManager.default.fileExists(atPath: remembered) else {
                clearRekordboxLibrary()
                rekordboxMessage = L("O XML exportado do rekordbox não está mais no lugar. Exporte a coleção de novo e escolha o arquivo.")
                return false
            }
            loadRekordboxXML(URL(fileURLWithPath: remembered))
        }
        guard let result = rekordboxResult() else {
            if rekordboxMessage == nil { rekordboxMessage = L("Escolha primeiro o XML exportado do rekordbox.") }
            return false
        }
        guard !Self.sameFile(url, URL(fileURLWithPath: remembered)) else {
            rekordboxMessage = L("Escolha outro nome: este é o arquivo que você exportou do rekordbox, e o Clave não escreve por cima dele.")
            return false
        }
        guard result.summary.exported > 0 || result.summary.playlists > 0 else {
            rekordboxMessage = L("Não há nada para levar: nenhuma faixa do Clave tem cues novos para o rekordbox.")
            return false
        }
        do {
            try result.xml.write(to: url, options: .atomic)
            storedExportSettings.lastRekordboxExport = Date().timeIntervalSince1970
            settings.exportSettings = storedExportSettings
            rekordboxMessage = L("XML salvo em \(url.lastPathComponent). Agora siga os passos abaixo no rekordbox.")
            return true
        } catch {
            rekordboxMessage = L("Não consegui salvar o arquivo: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Serato e Traktor (desligados por padrão; não conferidos nos programas de verdade)

    /// As faixas a levar: as selecionadas na tabela ou, sem seleção, a coleção inteira.
    private func tracksForOtherDJ() -> [ExportTrack] {
        let all = (try? ExportData.tracks(trackStore)) ?? []
        return selection.isEmpty ? all : all.filter { selection.contains($0.track.id) }
    }

    /// Pede a confirmação para gravar os cues do Serato dentro dos arquivos. Nada é alterado aqui.
    func requestSeratoCues() {
        guard storedExportSettings.seratoEnabled, !isWriting else { return }
        pendingSeratoRequest = true
    }

    /// O botão "Gravar" da confirmação do Serato. Usa o mesmo ciclo da gravação de tags: dá para parar,
    /// mostra o andamento e deixa o app fechar depois da faixa em curso.
    @discardableResult
    func startSeratoCues() -> Task<Void, Never>? {
        guard pendingSeratoRequest, storedExportSettings.seratoEnabled, !isWriting else { return nil }
        pendingSeratoRequest = false
        let tracks = tracksForOtherDJ()
        isWriting = true
        writeProgress = (0, tracks.count)
        let task = Task { await self.writeSeratoCues(tracks) }
        writeTask = task
        return task
    }

    /// Grava os cues do Serato, pela mesma via segura das tags, e conta o que aconteceu.
    func confirmSeratoCues() async {
        await startSeratoCues()?.value
    }

    private func writeSeratoCues(_ tracks: [ExportTrack]) async {
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            SeratoExport.writeCues(tracks, replaceExisting: false, isCancelled: { Task.isCancelled }) { done, total in
                Task { @MainActor in
                    guard let self, self.isWriting else { return }
                    self.writeProgress = (done, total)
                }
            }
        }
        seratoWork = work
        let summary = await work.value
        seratoWork = nil
        isWriting = false
        writeProgress = nil
        writeTask = nil
        var parts: [String] = []
        if summary.written > 0 { parts.append(summary.written == 1 ? L("1 arquivo gravado") : L("\(summary.written) arquivos gravados")) }
        if summary.unchanged > 0 { parts.append(summary.unchanged == 1 ? L("1 já estava em dia") : L("\(summary.unchanged) já estavam em dia")) }
        if summary.keptExistingCues > 0 {
            parts.append(summary.keptExistingCues == 1
                ? L("1 já tinha marcações do Serato e ficou de fora") : L("\(summary.keptExistingCues) já tinham marcações do Serato e ficaram de fora"))
        }
        if summary.unsupportedFormat > 0 { parts.append(L("\(summary.unsupportedFormat) em formato que o Clave não grava para o Serato (só MP3 e AIFF)")) }
        if summary.withoutCues > 0 { parts.append(summary.withoutCues == 1 ? L("1 sem cues") : L("\(summary.withoutCues) sem cues")) }
        if !summary.failures.isEmpty { parts.append(summary.failures.count == 1 ? L("1 não foi gravado") : L("\(summary.failures.count) não foram gravados")) }
        let handled = summary.written + summary.unchanged + summary.keptExistingCues + summary.unsupportedFormat
            + summary.withoutCues + summary.failures.count
        if handled < tracks.count { parts.append(L("gravação interrompida")) }
        otherDJMessage = L("Serato: ") + (parts.isEmpty ? L("nada a gravar") : parts.joined(separator: " · ")) + "."
        writeReport = summary.failures.isEmpty ? nil : summary.failures
        reload()
        let done = afterWriting
        afterWriting = nil
        done?()
    }

    func chooseSeratoFolder() {
        guard storedExportSettings.seratoEnabled else { return }
        let panel = NSOpenPanel()
        panel.title = L("Pasta _Serato_")
        panel.prompt = L("Escolher")
        panel.message = L("Escolha a pasta _Serato_ (fica dentro da pasta Música, ou na raiz do disco externo).")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeSeratoCrates(to: url)
    }

    /// Cria um crate por playlist do Clave dentro da pasta `_Serato_` escolhida.
    func writeSeratoCrates(to folder: URL) {
        guard storedExportSettings.seratoEnabled else { return }
        do {
            let tracks = try ExportData.tracks(trackStore)
            let playlists = try ExportData.playlists(playlistStore, trackStore)
            let result = try SeratoExport.writeCrates(playlists, tracks: tracks, seratoFolder: folder)
            var text = result.crates == 1 ? L("Serato: 1 crate criado") : L("Serato: \(result.crates) crates criados")
            text += L(" em \(folder.lastPathComponent)/Subcrates.")
            if result.skippedOtherVolume > 0 {
                text += result.skippedOtherVolume == 1
                    ? L(" 1 faixa de outro disco ficou de fora.")
                    : L(" \(result.skippedOtherVolume) faixas de outro disco ficaram de fora.")
            }
            otherDJMessage = text
        } catch {
            otherDJMessage = L("Não consegui criar os crates: \(error.localizedDescription)")
        }
    }

    func chooseTraktorCollection() {
        guard storedExportSettings.traktorEnabled else { return }
        let panel = NSOpenPanel()
        panel.title = L("Coleção do Traktor")
        panel.prompt = L("Escolher")
        panel.message = L("Escolha o arquivo collection.nml do Traktor. O Clave faz uma cópia de segurança antes de alterar.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportToTraktor(collection: url)
    }

    /// Leva cues e playlists para o `collection.nml` escolhido, com cópia de segurança antes.
    func exportToTraktor(collection: URL) {
        guard storedExportSettings.traktorEnabled else { return }
        do {
            let tracks = try ExportData.tracks(trackStore)
            let playlists = try ExportData.playlists(playlistStore, trackStore)
            let summary = try TraktorExport.apply(to: collection, tracks: tracks, playlists: playlists, replaceExisting: false)
            var parts: [String] = []
            if summary.updated > 0 { parts.append(summary.updated == 1 ? L("1 faixa ganhou cues") : L("\(summary.updated) faixas ganharam cues")) }
            if summary.keptExistingCues > 0 {
                parts.append(summary.keptExistingCues == 1 ? L("1 já tinha cues e ficou de fora") : L("\(summary.keptExistingCues) já tinham cues e ficaram de fora"))
            }
            if summary.notInTraktor > 0 {
                parts.append(summary.notInTraktor == 1 ? L("1 não está na coleção do Traktor") : L("\(summary.notInTraktor) não estão na coleção do Traktor"))
            }
            if summary.playlists > 0 { parts.append(summary.playlists == 1 ? L("1 playlist") : L("\(summary.playlists) playlists")) }
            if summary.backupName.isEmpty {
                otherDJMessage = L("Nada mudou no Traktor") + (parts.isEmpty ? "." : ": " + parts.joined(separator: " · ") + ".")
            } else {
                otherDJMessage = L("Traktor: ") + parts.joined(separator: " · ") + L(". Cópia de segurança: \(summary.backupName).")
            }
        } catch TraktorError.notTraktorCollection {
            otherDJMessage = L("Este arquivo não é uma coleção do Traktor (collection.nml). Nada foi alterado.")
        } catch TraktorError.backupFailed {
            otherDJMessage = L("Não consegui fazer a cópia de segurança, então a coleção do Traktor não foi alterada.")
        } catch {
            otherDJMessage = L("Não consegui alterar a coleção do Traktor: \(error.localizedDescription)")
        }
    }

    // MARK: - Exportar as faixas de um mashup e os acordes

    /// As duas faixas de um mashup para levar a outro programa: os arquivos como estão ou, com `adjusted`,
    /// cópias em WAV já no BPM e no tom do mashup, feitas numa pasta temporária.
    func mashupFiles(_ mashup: Mashup, adjusted: Bool) async throws -> [URL] {
        let pair = [(mashup.trackA, mashup.shiftA), (mashup.trackB, mashup.shiftB)]
        for (track, _) in pair where !FileManager.default.fileExists(atPath: track.path) {
            throw MashupExportError.missingFile(track.url.lastPathComponent)
        }
        guard adjusted else { return pair.map(\.0.url) }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(MashupExport.temporaryPrefix + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw MashupExportError.failed(L("Não consegui criar a pasta temporária para as versões ajustadas."))
        }
        mashupTemporaryFolders.append(folder)
        let master = mashup.masterBPM ?? mashup.trackA.bpm
        var result: [URL] = []
        for (track, shift) in pair {
            let rate = track.bpm.flatMap { bpm in master.map { MixMath.rate(trackBPM: bpm, masterBPM: $0) } } ?? 1
            let name = MashupExport.renderedName(
                for: track, bpm: track.bpm.map { $0 * rate }, key: track.key.map { MixMath.transposed($0, by: shift) })
            // A mesma faixa nos dois lados daria o mesmo nome: a segunda ganha um "2".
            let destination = folder.appendingPathComponent(result.contains { $0.lastPathComponent == name } ? "2 " + name : name)
            try await MashupExport.render(track.url, rate: rate, semitones: shift, to: destination)
            result.append(destination)
        }
        return result
    }

    /// Apaga as versões ajustadas feitas para a janela de exportação. Chamado ao sair do app: enquanto ele
    /// está aberto as cópias ficam, porque o dono pode ter arrastado ou copiado uma delas para outro programa.
    func discardMashupTemporaries() {
        for folder in mashupTemporaryFolders { try? FileManager.default.removeItem(at: folder) }
        mashupTemporaryFolders = []
    }

    /// Copia os arquivos para a pasta, sem escrever por cima de nada, e conta o que aconteceu.
    @discardableResult
    func saveCopies(_ urls: [URL], to folder: URL) -> Bool {
        do {
            let copied = try MashupExport.copy(urls, to: folder)
            statusMessage = copied.count == 1
                ? L("1 arquivo salvo em \(folder.lastPathComponent).")
                : L("\(copied.count) arquivos salvos em \(folder.lastPathComponent).")
            return true
        } catch {
            statusMessage = MashupExport.userMessage(error)
            return false
        }
    }

    /// Pergunta a pasta e copia os arquivos para ela. Devolve a frase com o resultado (para a janela que
    /// chamou mostrar: a barra de status fica escondida atrás dela), ou `nil` se o dono desistiu.
    @discardableResult
    func chooseFolderAndSave(_ urls: [URL]) -> (ok: Bool, text: String)? {
        let panel = NSOpenPanel()
        panel.title = L("Salvar as faixas numa pasta")
        panel.prompt = L("Salvar aqui")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        let saved = saveCopies(urls, to: folder)
        return (saved, statusMessage ?? "")
    }

    /// Põe os arquivos na área de transferência, para colar no Finder ou em outro programa.
    func copyToClipboard(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
        statusMessage = urls.count == 1 ? L("1 arquivo copiado.") : L("\(urls.count) arquivos copiados.")
    }

    /// Grava os acordes guardados da faixa num arquivo MIDI.
    @discardableResult
    func exportChordsAsMIDI(_ trackID: Int64, to url: URL) -> Bool {
        guard let analysis = try? trackStore.analysis(for: trackID),
              let chords = analysis.chords, chords.contains(where: { $0.chord != nil }) else {
            statusMessage = L("Esta faixa não tem acordes para exportar.")
            return false
        }
        let bpm = (try? trackStore.track(id: trackID))?.bpm ?? analysis.tempo?.bpm ?? 120
        do {
            try ChordMIDI.data(events: chords, bpm: bpm, end: analysis.analyzedSeconds).write(to: url, options: .atomic)
            statusMessage = L("Acordes salvos em \(url.lastPathComponent).")
            return true
        } catch {
            statusMessage = L("Não consegui salvar o arquivo MIDI: \(error.localizedDescription)")
            return false
        }
    }

    func chooseWhereToSaveMIDI(_ trackID: Int64) {
        guard let track = try? trackStore.track(id: trackID) else { return }
        guard (try? trackStore.analysis(for: trackID))?.chords?.contains(where: { $0.chord != nil }) == true else {
            statusMessage = L("Esta faixa não tem acordes para exportar.")
            return
        }
        let panel = NSSavePanel()
        panel.title = L("Exportar acordes em MIDI")
        panel.nameFieldStringValue = (track.title.isEmpty ? L("acordes") : track.title)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + L(" - acordes.mid")
        panel.allowedContentTypes = [.midi]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportChordsAsMIDI(trackID, to: url)
    }

    // MARK: - Limpar tags

    /// Procura lixo nas tags das faixas dadas e mostra as limpezas possíveis. Nada muda até o dono aceitar.
    func proposeCleanup(_ ids: Set<Int64>) {
        let chosen = tracks.filter { ids.contains($0.id) }
        let proposals = TagCleaner.proposals(for: chosen)
        if proposals.isEmpty {
            cleanupProposals = nil
            statusMessage = chosen.isEmpty
                ? L("Selecione as faixas que quer limpar.")
                : L("Não achei nada para limpar nas faixas selecionadas.")
        } else {
            cleanupProposals = proposals
        }
    }

    /// Aplica só as limpezas que o dono deixou marcadas.
    func applyCleanup(_ accepted: Set<String>) {
        guard let proposals = cleanupProposals else { return }
        cleanupProposals = nil
        guard !isWriting else {
            statusMessage = L("Espere a gravação terminar para editar.")
            return
        }
        var edits: [Int64: TrackEdit] = [:]
        var count = 0
        for proposal in proposals where accepted.contains(proposal.id) {
            var edit = edits[proposal.trackID] ?? TrackEdit()
            switch proposal.field {
            case .title: edit.title = proposal.after
            case .artist: edit.artist = proposal.after
            case .album: edit.album = proposal.after
            case .comment: edit.comment = proposal.after
            default: continue
            }
            edits[proposal.trackID] = edit
            count += 1
        }
        guard count > 0 else { return }
        do {
            for (id, edit) in edits { try trackStore.edit(ids: [id], edit) }
            reload()
            statusMessage = (count == 1 ? L("1 limpeza feita") : L("\(count) limpezas feitas"))
                + L(". Elas vão para os arquivos quando você gravar.")
        } catch {
            statusMessage = L("Não consegui limpar: \(error.localizedDescription)")
        }
    }

    // MARK: - Playlists

    func addToPlaylist(_ trackIDs: [Int64], playlistID: Int64) {
        do {
            try playlistStore.add(trackIDs: trackIDs, to: playlistID)
            reload()
        } catch {
            statusMessage = L("Não consegui adicionar à playlist.")
        }
    }

    func removeFromCurrentPlaylist(_ ids: Set<Int64>) {
        guard case .playlist(let playlistID) = storedFilter.list else { return }
        try? playlistStore.remove(trackIDs: Array(ids), from: playlistID)
        reload()
    }

    func savePlaylist(id: Int64?, name: String, emoji: String, parentID: Int64?, isFolder: Bool) {
        do {
            if let id {
                try playlistStore.rename(id: id, name: name, emoji: emoji)
            } else {
                try playlistStore.create(name: name, emoji: emoji, parentID: parentID, isFolder: isFolder)
            }
            reload()
        } catch PlaylistError.emptyName {
            statusMessage = L("Dê um nome para a playlist.")
        } catch {
            statusMessage = L("Não consegui salvar a playlist.")
        }
    }

    func movePlaylist(id: Int64, toFolder folderID: Int64?) {
        do {
            try playlistStore.move(id: id, toParent: folderID)
            reload()
        } catch PlaylistError.wouldCreateCycle {
            statusMessage = L("Uma pasta não pode ir para dentro dela mesma.")
        } catch {
            statusMessage = L("Não consegui mover.")
        }
    }

    func deletePlaylist(id: Int64) {
        try? playlistStore.delete(id: id)
        if case .playlist = storedFilter.list, playlistStillMissing() {
            filter.list = .all
        } else {
            reload()
        }
    }

    private func playlistStillMissing() -> Bool {
        guard case .playlist(let id) = storedFilter.list else { return false }
        let tree = (try? playlistStore.tree()) ?? []
        func contains(_ nodes: [PlaylistNode]) -> Bool {
            nodes.contains { $0.id == id || contains($0.children ?? []) }
        }
        return !contains(tree)
    }

    // MARK: - Fila de análise

    private func listenToQueue() {
        let events = queue.events
        Task { [weak self] in
            for await _ in events {
                self?.scheduleReload()
            }
        }
    }

    /// Junta vários avisos da fila numa só atualização da tela.
    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.reloadScheduled = false
            self?.reload()
        }
    }

    private func isPlaylist(_ list: LibraryList) -> Bool {
        if case .playlist = list { return true }
        return false
    }
}
