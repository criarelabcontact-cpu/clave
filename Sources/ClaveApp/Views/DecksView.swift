import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// A aba Decks: os dois decks em cima, com as ideias e o teste no meio, e a coleção embaixo.
struct DecksView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                DeckPanel(deck: .a)
                Divider()
                DeckCenter()
                    .frame(width: 232)
                Divider()
                DeckPanel(deck: .b)
            }
            .frame(height: 270)
            Divider()
            LibraryBody()
            Divider()
            StatusBar()
        }
        .background(Color.brandBackground)
        .navigationTitle("Clave")
    }
}

/// A parte de baixo da janela: os filtros e a tabela, ou a lista de mashups favoritos.
struct LibraryBody: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.filter.list == .mashups {
            MashupsView()
        } else {
            FilterBar()
            Divider()
            TrackTableView()
        }
    }
}

/// A coluna do meio: modo, ideias, testar, salvar, BPM mestre e crossfader.
struct DeckCenter: View {
    @Environment(AppModel.self) private var model
    @State private var showingFilter = false

    var body: some View {
        let decks = model.decks
        VStack(spacing: 8) {
            Picker(L("Modo"), selection: Binding(get: { decks.mode }, set: { decks.mode = $0 })) {
                Text(L("Mashup")).tag(MixMode.mashup)
                Text(L("DJ Mix")).tag(MixMode.djMix)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(L("Mashup: ouvir as duas faixas uma por cima da outra. DJ Mix: ouvir a passagem de uma para a outra."))

            ideas(decks)

            Button {
                decks.toggleTest()
            } label: {
                Label(
                    decks.isTesting ? L("Parar") : (decks.mode == .mashup ? L("Testar mashup") : L("Testar DJ mix")),
                    systemImage: decks.isTesting ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BrandButtonStyle())
            .disabled(decks.state(.a).track == nil)
            .help(L("Toca os dois decks juntos, com as batidas casadas (barra de espaço)"))

            Button {
                if decks.mode == .mashup {
                    decks.saveMashup()
                } else {
                    model.showSaveToPlaylist = true
                }
            } label: {
                Label(decks.mode == .mashup ? L("Salvar mashup") : L("Salvar na playlist…"), systemImage: decks.mode == .mashup ? "star" : "text.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .disabled(decks.state(.a).track == nil || decks.state(.b).track == nil)
            .help(decks.mode == .mashup
                ? L("Guarda este par em Mashups favoritos")
                : L("Põe as duas faixas numa playlist, na ordem, e segue para a próxima"))

            masterTempo(decks)
            crossfader(decks)

            // O último aviso; sem aviso, por que não há ideias para a faixa do deck A.
            if let notice = decks.notice ?? decks.ideasHint {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
    }

    private func ideas(_ decks: DecksModel) -> some View {
        HStack(spacing: 4) {
            Text(decks.mode == .mashup ? L("Ideias") : L("Ideias de playlist"))
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 2)
            Button { decks.previousIdea() } label: { Image(systemName: "chevron.left") }
                .disabled(decks.ideas.isEmpty)
                .help(L("Ideia anterior"))
                .accessibilityLabel(L("Ideia anterior"))
            Text(decks.ideaCounterText)
                .monospacedDigit()
                .frame(minWidth: 40)
                .help(L("Qual das ideias está no deck B, e quantas há para a faixa do deck A"))
            Button { decks.nextIdea() } label: { Image(systemName: "chevron.right") }
                .disabled(decks.ideas.isEmpty)
                .help(L("Próxima ideia"))
                .accessibilityLabel(L("Próxima ideia"))
            Button { showingFilter.toggle() } label: {
                Image(systemName: decks.ideaFilter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .help(L("Filtro de ideias: só de uma playlist, de uma faixa de BPM ou de energia"))
            .accessibilityLabel(L("Filtro de ideias"))
            .popover(isPresented: $showingFilter, arrowEdge: .bottom) { IdeaFilterEditor() }
        }
        .buttonStyle(.borderless)
    }

    private func masterTempo(_ decks: DecksModel) -> some View {
        HStack(spacing: 4) {
            Text(L("BPM mestre")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Stepper(
                value: Binding(get: { decks.masterBPM ?? 120 }, set: { decks.setMasterBPM(($0 * 2).rounded() / 2) }),
                in: 40...250, step: 0.5
            ) {
                Text(decks.masterBPM.map { $0 == $0.rounded() ? String(Int($0)) : String(format: "%.1f", $0).replacingOccurrences(of: ".", with: ",") } ?? "—")
                    .monospacedDigit()
            }
            .disabled(decks.masterBPM == nil)
            .help(L("O andamento em que as duas faixas tocam. Mude para ouvir as duas no BPM em que você vai tocar."))
            Button { decks.setMasterBPM(nil) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .disabled(decks.masterBPM == nil || decks.masterBPM == decks.state(.a).track?.bpm)
                .help(L("Voltar ao BPM da faixa do deck A"))
                .accessibilityLabel(L("Voltar ao BPM do deck A"))
        }
    }

    private func crossfader(_ decks: DecksModel) -> some View {
        HStack(spacing: 6) {
            Text("A").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Slider(value: Binding(get: { decks.engine.crossfader }, set: { decks.engine.crossfader = $0 }), in: 0...1)
                .tint(Color.brandAccent)
                .controlSize(.small)
                .help(L("Crossfader: à esquerda só o deck A, à direita só o B, no meio os dois"))
                .accessibilityLabel(L("Crossfader"))
            Text("B").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Divider().frame(height: 14)
            Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(get: { decks.engine.masterVolume }, set: { model.setVolume($0) }), in: 0...1)
                .tint(Color.brandAccent)
                .controlSize(.small)
                .frame(width: 46)
                .help(L("Volume geral"))
                .accessibilityLabel(L("Volume geral"))
        }
    }
}

/// O filtro de ideias: restringe as sugestões a uma playlist, a uma faixa de BPM ou a uma faixa de energia.
struct IdeaFilterEditor: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let decks = model.decks
        let filter = decks.ideaFilter
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Filtro de ideias")).font(.headline)
            Picker(L("Procurar em"), selection: Binding(get: { filter.playlistID }, set: { value in change { $0.playlistID = value } })) {
                Text(L("Toda a coleção")).tag(Int64?.none)
                ForEach(model.flatPlaylists, id: \.id) { playlist in
                    Text(playlist.title).tag(Int64?.some(playlist.id))
                }
            }
            Toggle(L("Só BPM entre"), isOn: Binding(get: { filter.bpmRange != nil }, set: { on in
                let center = (decks.masterBPM ?? 124).rounded()
                change { $0.bpmRange = on ? (center - 6)...(center + 6) : nil }
            }))
            if let range = filter.bpmRange {
                HStack {
                    Stepper("\(Int(range.lowerBound))", value: Binding(get: { range.lowerBound }, set: { low in
                        change { $0.bpmRange = min(low, range.upperBound)...range.upperBound }
                    }), in: 40...250)
                    Text("e")
                    Stepper("\(Int(range.upperBound))", value: Binding(get: { range.upperBound }, set: { high in
                        change { $0.bpmRange = range.lowerBound...max(high, range.lowerBound) }
                    }), in: 40...250)
                }
                .monospacedDigit()
            }
            Toggle(L("Só energia entre"), isOn: Binding(get: { filter.energyRange != nil }, set: { on in
                let center = decks.state(.a).track?.energy ?? 6
                change { $0.energyRange = on ? max(1, center - 1)...min(10, center + 1) : nil }
            }))
            if let range = filter.energyRange {
                HStack {
                    Stepper("\(range.lowerBound)", value: Binding(get: { range.lowerBound }, set: { low in
                        change { $0.energyRange = min(low, range.upperBound)...range.upperBound }
                    }), in: 1...10)
                    Text("e")
                    Stepper("\(range.upperBound)", value: Binding(get: { range.upperBound }, set: { high in
                        change { $0.energyRange = range.lowerBound...max(high, range.lowerBound) }
                    }), in: 1...10)
                }
                .monospacedDigit()
            }
            HStack {
                Text(decks.ideas.count == 1 ? L("1 ideia") : L("\(decks.ideas.count) ideias"))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Limpar")) { decks.ideaFilter = IdeaFilter() }
                    .disabled(!filter.isActive)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func change(_ edit: (inout IdeaFilter) -> Void) {
        var filter = model.decks.ideaFilter
        edit(&filter)
        model.decks.ideaFilter = filter
    }
}
