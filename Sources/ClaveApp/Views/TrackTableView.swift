import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// Chaves de ordenação sem valores vazios, para os cabeçalhos da tabela.
/// A ordem de verdade vem do banco; aqui só importa saber qual coluna foi clicada.
extension Track {
    var sortPosition: Int { playlistPosition ?? 0 }
    var sortKey: Int { key?.wheelOrder ?? Int.max }
    var sortKeyName: String { key?.name ?? "" }
    var sortEnergy: Int { energy ?? Int.max }
    var sortBpm: Double { bpm ?? .greatestFiniteMagnitude }
}

struct TrackTableView: View {
    @Environment(AppModel.self) private var model
    @State private var sortOrder: [KeyPathComparator<Track>] = []
    @State private var customization = TableColumnCustomization<Track>()

    var body: some View {
        @Bindable var model = model
        Table(of: Track.self, selection: $model.selection, sortOrder: $sortOrder, columnCustomization: $customization) {
            identityColumns
            analysisColumns
            detailColumns
        } rows: {
            ForEach(model.tracks) { track in
                TableRow(track)
                    .draggable(model.dragPayload(for: track))
            }
        }
        // O fundo da marca aparece por trás das linhas.
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: Int64.self) { ids in
            rowMenu(ids)
        } primaryAction: { ids in
            if let id = ids.first { model.activate(trackID: id) }
        }
        .onChange(of: sortOrder) { _, order in apply(order) }
        .onChange(of: model.isShowingPlaylist, initial: true) { _, inPlaylist in
            customization[visibility: "position"] = inPlaylist ? .visible : .hidden
        }
        .overlay {
            if model.tracks.isEmpty { emptyState }
        }
        .confirmationDialog(
            model.pendingRemoval.count == 1
                ? L("Remover esta faixa da coleção?")
                : L("Remover \(model.pendingRemoval.count) faixas da coleção?"),
            isPresented: Binding(get: { !model.pendingRemoval.isEmpty }, set: { if !$0 { model.pendingRemoval = [] } })
        ) {
            Button(L("Remover"), role: .destructive) {
                let ids = model.pendingRemoval
                model.pendingRemoval = []
                model.removeFromCollection(ids)
            }
            Button(L("Cancelar"), role: .cancel) { model.pendingRemoval = [] }
        } message: {
            Text(L("Os arquivos de música não são apagados. Cues e notas destas faixas se perdem."))
        }
    }

    // MARK: - Colunas

    @TableColumnBuilder<Track, KeyPathComparator<Track>>
    private var identityColumns: some TableColumnContent<Track, KeyPathComparator<Track>> {
        TableColumn("#", value: \.sortPosition) { track in
            Text(track.playlistPosition.map(String.init) ?? "")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .width(min: 24, ideal: 30, max: 44)
        .customizationID("position")

        TableColumn(L("Capa")) { track in
            ArtworkCell(model: model, track: track)
        }
        .width(34)
        .customizationID("artwork")

        TableColumn(L("Artista"), value: \.artist) { track in
            TextCell(model: model, text: track.artist, track: track)
        }
        .customizationID("artist")

        TableColumn(L("Título"), value: \.title) { track in
            TitleCell(model: model, track: track)
        }
        .width(min: 140, ideal: 240)
        .customizationID("title")
    }

    @TableColumnBuilder<Track, KeyPathComparator<Track>>
    private var analysisColumns: some TableColumnContent<Track, KeyPathComparator<Track>> {
        TableColumn(L("Tom"), value: \.sortKey) { track in
            KeyCell(model: model, track: track)
        }
        .width(min: 60, ideal: 96, max: 130)
        .customizationID("key")

        TableColumn(L("Energia"), value: \.sortEnergy) { track in
            NumberCell(model: model, text: track.energy.map(String.init), track: track)
        }
        .width(min: 46, ideal: 58, max: 70)
        .customizationID("energy")

        TableColumn("BPM", value: \.sortBpm) { track in
            NumberCell(model: model, text: track.bpm.map { String(Int($0.rounded())) }, track: track)
        }
        .width(min: 54, ideal: 60, max: 76)
        .customizationID("bpm")

        TableColumn(L("Nome"), value: \.sortKeyName) { track in
            NumberCell(model: model, text: track.key?.name, track: track)
        }
        .width(min: 50, ideal: 84, max: 100)
        .customizationID("keyName")

        TableColumn(L("Cues"), value: \.cueCount) { track in
            NumberCell(model: model, text: track.state == .ready ? String(track.cueCount) : nil, track: track)
        }
        .width(min: 36, ideal: 44, max: 56)
        .customizationID("cues")
    }

    @TableColumnBuilder<Track, KeyPathComparator<Track>>
    private var detailColumns: some TableColumnContent<Track, KeyPathComparator<Track>> {
        TableColumn(L("Acordes")) { track in
            Text(track.chordLoop.isEmpty ? (track.state == .ready ? "—" : "") : ChordNotation.loopText(track.chordLoop, in: track.key))
                .lineLimit(1)
                .foregroundStyle(track.chordLoop.isEmpty || model.isMissing(track) ? .tertiary : .primary)
                .help(L("A volta de acordes que mais se repete na faixa, pelo grau dentro do tom"))
        }
        .width(min: 70, ideal: 130, max: 220)
        .customizationID("chords")

        TableColumn(L("Troca")) { track in
            Text(track.chordBeats == nil ? (track.state == .ready ? "—" : "") : ChordNotation.rhythmText(track.chordBeats))
                .lineLimit(1)
                .foregroundStyle(track.chordBeats == nil || model.isMissing(track) ? .tertiary : .primary)
                .help(L("De quanto em quanto tempo o acorde troca"))
        }
        .width(min: 60, ideal: 110, max: 150)
        .customizationID("chordRhythm")

        TableColumn(L("Gênero"), value: \.genre) { track in
            TextCell(model: model, text: track.genre, track: track)
        }
        .customizationID("genre")

        TableColumn(L("Comentário"), value: \.comment) { track in
            TextCell(model: model, text: track.comment, track: track)
        }
        .customizationID("comment")

        TableColumn(L("Nota"), value: \.rating) { track in
            RatingCell(model: model, track: track)
        }
        .width(min: 70, ideal: 78, max: 90)
        .customizationID("rating")
    }

    // MARK: - Ordenação

    private func apply(_ order: [KeyPathComparator<Track>]) {
        guard let first = order.first else { return }
        let keyPath = first.keyPath
        let sort: TrackSort
        if keyPath == \Track.sortPosition { sort = .playlistPosition }
        else if keyPath == \Track.artist { sort = .artist }
        else if keyPath == \Track.title { sort = .title }
        else if keyPath == \Track.sortKey { sort = .key }
        else if keyPath == \Track.sortEnergy { sort = .energy }
        else if keyPath == \Track.sortBpm { sort = .bpm }
        else if keyPath == \Track.sortKeyName { sort = .keyName }
        else if keyPath == \Track.cueCount { sort = .cueCount }
        else if keyPath == \Track.genre { sort = .genre }
        else if keyPath == \Track.comment { sort = .comment }
        else if keyPath == \Track.rating { sort = .rating }
        else { return }
        let ascending = first.order == .forward
        // Recarregar a lista dentro do clique no cabeçalho faz a tabela se atualizar no meio de si mesma.
        DispatchQueue.main.async { model.setSort(sort, ascending: ascending) }
    }

    // MARK: - Menu de contexto

    @ViewBuilder
    private func rowMenu(_ ids: Set<Int64>) -> some View {
        if ids.isEmpty {
            Button(L("Adicionar músicas…")) { model.chooseFilesToAdd() }
        } else {
            Button(L("Dados da música")) {
                model.selection = ids
                model.showInfoPanel = true
            }
            Button(L("Analisar de novo")) { model.reanalyze(ids) }
            Button(ids.count == 1 ? L("Gravar no arquivo…") : L("Gravar nos arquivos…")) {
                afterEndingEdits { model.requestWrite(ids) }
            }
            Button(L("Limpar tags…")) {
                afterEndingEdits { model.proposeCleanup(ids) }
            }
            Menu(L("Adicionar à playlist")) {
                if model.flatPlaylists.isEmpty {
                    Text(L("Crie uma playlist na barra lateral"))
                }
                ForEach(model.flatPlaylists, id: \.id) { playlist in
                    Button(playlist.title) {
                        let ordered = model.tracks.filter { ids.contains($0.id) }.map(\.id)
                        model.addToPlaylist(ordered, playlistID: playlist.id)
                    }
                }
            }
            if model.isShowingPlaylist {
                Button(L("Tirar desta playlist")) { model.removeFromCurrentPlaylist(ids) }
            }
            Button(L("Mostrar no Finder")) { model.revealInFinder(ids) }
            if ids.count == 1, let id = ids.first {
                Button(L("Exportar acordes em MIDI…")) { model.chooseWhereToSaveMIDI(id) }
                Button(L("Carregar no deck A")) {
                    model.tab = .decks
                    model.decks.loadAnchor(trackID: id)
                }
                Button(L("Carregar no deck B")) {
                    model.tab = .decks
                    model.decks.load(trackID: id, on: .b)
                }
            }
            Divider()
            Button(L("Remover da coleção…"), role: .destructive) { model.pendingRemoval = ids }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: model.counts.all == 0 ? "music.note.list" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            if model.counts.all == 0 {
                Text(L("Sua coleção está vazia"))
                    .font(.title3.weight(.semibold))
                Text(L("Arraste músicas ou pastas para esta janela, ou use o botão + lá em cima."))
                    .foregroundStyle(.secondary)
                Button(L("Adicionar músicas…")) { model.chooseFilesToAdd() }
                    .controlSize(.large)
                    .padding(.top, 4)
            } else {
                Text(L("Nenhuma faixa aqui"))
                    .font(.title3.weight(.semibold))
                Text(model.filter.hasActiveFilters || !model.filter.search.isEmpty
                    ? L("Nada combina com a busca e os filtros de agora.")
                    : model.filter.list == .dynamic
                        ? (model.filter.reference == nil
                            ? L("Carregue uma faixa: aqui aparecem as da coleção que encaixam com ela em tom e energia.")
                            : L("Nenhuma faixa da coleção encaixa em tom e energia com a faixa carregada."))
                        : L("Esta lista ainda não tem faixas."))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(30)
    }
}

// MARK: - Células
//
// As células recebem o modelo como parâmetro. Buscar no ambiente (@Environment) dentro da tabela
// derruba o app ao reordenar: a tabela recria as células fora da árvore que carrega o ambiente.

/// Texto comum; fica apagado quando o arquivo da faixa sumiu do disco.
private struct TextCell: View {
    let model: AppModel
    let text: String
    let track: Track

    var body: some View {
        Text(text)
            .lineLimit(1)
            .foregroundStyle(model.isMissing(track) ? .tertiary : .primary)
    }
}

private struct TitleCell: View {
    let model: AppModel
    let track: Track

    var body: some View {
        HStack(spacing: 6) {
            if track.pendingWrite {
                Circle()
                    .fill(.orange)
                    .frame(width: 6, height: 6)
                    .help(L("Tem alteração ainda não gravada no arquivo"))
            }
            Text(track.title)
                .lineLimit(1)
                .foregroundStyle(model.isMissing(track) ? .tertiary : .primary)
            if model.isMissing(track) {
                Text(L("arquivo não encontrado"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
    }
}

/// Número ou texto curto; "—" quando não há valor.
private struct NumberCell: View {
    let model: AppModel
    let text: String?
    let track: Track

    var body: some View {
        Text(text ?? (track.state == .ready ? "—" : ""))
            .monospacedDigit()
            .foregroundStyle(text == nil || model.isMissing(track) ? .tertiary : .primary)
    }
}

/// O tom numa pastilha colorida; enquanto não há análise, o estado da faixa.
private struct KeyCell: View {
    let model: AppModel
    let track: Track

    var body: some View {
        switch track.state {
        case .queued:
            Text(L("na fila")).foregroundStyle(.secondary)
        case .analyzing:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(L("analisando…")).foregroundStyle(.secondary)
            }
        case .failed:
            Label(L("erro"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help(track.errorMessage ?? L("Não consegui analisar esta faixa."))
        case .ready:
            if let key = track.key {
                KeyChip(key: key, display: model.keyDisplay)
                    .opacity(model.isMissing(track) ? 0.45 : 1)
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
    }
}

private struct ArtworkCell: View {
    let model: AppModel
    let track: Track

    var body: some View {
        Group {
            if let image = model.artwork(for: track.id) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// Cinco pontos; clicar no mesmo ponto de novo tira a nota.
private struct RatingCell: View {
    let model: AppModel
    let track: Track

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { value in
                Circle()
                    .fill(value <= track.rating ? Color.brandAccentText : Color.secondary.opacity(0.25))
                    .frame(width: 9, height: 9)
                    .contentShape(Rectangle().inset(by: -3))
                    .onTapGesture { model.setRating(value, for: track) }
            }
        }
        .help(track.rating == 0 ? L("Sem nota") : L("Nota \(track.rating) de 5"))
    }
}
