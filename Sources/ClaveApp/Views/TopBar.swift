import ClaveLanguage
import ClaveLibrary
import SwiftUI

/// A janela inteira: barra lateral à esquerda, coleção à direita.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 340)
        } detail: {
            switch model.tab {
            case .collection: CollectionView()
            case .decks: DecksView()
            case .guide: GuideView().navigationTitle("Clave")
            case .settings: SettingsView().navigationTitle("Clave")
            }
        }
        .searchable(text: $model.filter.search, placement: .toolbar, prompt: L("Buscar"))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L("Área"), selection: $model.tab) {
                    ForEach(AppTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help(L("Coleção, decks, guia de uso e ajustes"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    // Alterna entre claro e escuro a partir do que está na tela agora.
                    model.appearance = colorScheme == .dark ? .light : .dark
                } label: {
                    Label(L("Claro ou escuro"), systemImage: colorScheme == .dark ? "sun.max" : "moon")
                }
                .help(colorScheme == .dark ? L("Mudar para o modo claro") : L("Mudar para o modo escuro"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.chooseFilesToAdd()
                } label: {
                    Label(L("Adicionar músicas"), systemImage: "plus")
                }
                .help(L("Adicionar arquivos de áudio ou pastas"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.tab = .collection
                    model.showInfoPanel.toggle()
                } label: {
                    Label(L("Dados da música"), systemImage: "sidebar.right")
                }
                .help(L("Mostrar ou esconder os dados da música"))
            }
        }
        .modifier(WriteFlowSheets())
        .modifier(ExportSheets())
        .sheet(item: $model.mashupToExport) { mashup in
            MashupExportSheet(mashup: mashup)
        }
        .sheet(item: $model.stemExport) { request in
            StemExportSheet(request: request)
        }
        .sheet(isPresented: $model.showSaveToPlaylist) {
            SaveToPlaylistSheet()
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { await model.importURLs(urls) }
            return !urls.isEmpty
        }
        // O âmbar da marca nos controles e o fundo da marca atrás de tudo. No modo claro, ícones e textos
        // de destaque usam o âmbar escuro, que dá leitura sobre fundo claro; barras e chaves ficam no âmbar cheio.
        .tint(Color.brandAccentText)
        .background(Color.brandBackground)
        .preferredColorScheme(model.colorScheme)
    }
}

/// Filtros em cima, tabela no meio, avisos embaixo.
struct CollectionView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            TrackPanelView()
            Divider()
            LibraryBody()
            Divider()
            StatusBar()
        }
        .background(Color.brandBackground)
        .navigationTitle("Clave")
        .inspector(isPresented: $model.showInfoPanel) {
            TrackInfoView()
                .inspectorColumnWidth(min: 280, ideal: 320, max: 440)
        }
    }
}

/// Linha fina no pé da janela: o último aviso e o andamento da análise.
struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            if let progress = model.writeProgress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .tint(Color.brandAccent)
                    .frame(width: 120)
                Text(L("Gravando \(min(progress.done + 1, progress.total)) de \(progress.total)…"))
                Button(L("Parar")) { model.stopWrite() }
                    .controlSize(.small)
                    .help(L("Para depois da faixa que está sendo gravada"))
            } else if model.isImporting {
                ProgressView().controlSize(.small)
                Text(L("Adicionando músicas…"))
            } else if model.counts.queue > 0 {
                ProgressView().controlSize(.small)
                Text(model.counts.queue == 1 ? L("Analisando 1 faixa…") : L("Analisando: faltam \(model.counts.queue) faixas…"))
            } else if let message = model.statusMessage {
                Text(message)
            } else {
                Text(L("Arraste músicas ou pastas para a janela para adicionar."))
            }
            Spacer()
            if model.counts.pendingWrite > 0, !model.isWriting {
                Button(model.counts.pendingWrite == 1
                    ? L("Gravar 1 faixa no arquivo…")
                    : L("Gravar \(model.counts.pendingWrite) faixas nos arquivos…")) {
                    afterEndingEdits { model.requestWriteAllPending() }
                }
                .controlSize(.small)
                .help(L("Escreve nos arquivos tudo o que está na lista A gravar nos arquivos"))
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
