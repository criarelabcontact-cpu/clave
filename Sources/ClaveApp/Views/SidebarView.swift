import ClaveLanguage
import AppKit
import ClaveLibrary
import SwiftUI

/// O que o dono está digitando ao criar ou renomear uma playlist ou pasta.
struct PlaylistDraft: Identifiable {
    let id = UUID()
    var playlistID: Int64?
    var name = ""
    var emoji = ""
    var parentID: Int64?
    var isFolder = false

    var title: String {
        if playlistID != nil { return isFolder ? L("Renomear pasta") : L("Renomear playlist") }
        return isFolder ? L("Nova pasta") : L("Nova playlist")
    }
}

/// Listas fixas da coleção e a árvore de pastas e playlists.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: Playlist?

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section(L("Coleção")) {
                fixedRow(.all, L("Todas"), "music.note.list", model.counts.all)
                fixedRow(.queue, L("Fila de análise"), "hourglass", model.counts.queue)
                fixedRow(.needsImprovement, L("A melhorar"), "waveform.badge.exclamationmark", model.counts.needsImprovement)
                fixedRow(.pendingWrite, L("A gravar nos arquivos"), "square.and.pencil", model.counts.pendingWrite)
                fixedRow(.recent, L("Recentes"), "clock", model.counts.recent)
                fixedRow(.dynamic, L("Combinam com a faixa"), "wand.and.stars", model.dynamicCount)
                    .help(L("As faixas que encaixam em tom e energia com a faixa carregada. Carregar outra refaz a lista."))
                fixedRow(.mashups, L("Mashups favoritos"), "star", model.mashupCount)
                    .help(L("Os pares de faixas que você salvou na aba Decks"))
            }
            Section {
                if model.playlistTree.isEmpty {
                    Text(L("Nenhuma playlist ainda"))
                        .foregroundStyle(.tertiary)
                }
                OutlineGroup(model.playlistTree, children: \.children) { node in
                    playlistRow(node)
                        .tag(LibraryList.playlist(node.id))
                }
            } header: {
                HStack {
                    Text(L("Playlists"))
                    Spacer()
                    Menu {
                        Button(L("Nova playlist")) { model.playlistDraft = PlaylistDraft() }
                        Button(L("Nova pasta")) { model.playlistDraft = PlaylistDraft(isFolder: true) }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(L("Nova playlist ou pasta"))
                }
            }
        }
        .listStyle(.sidebar)
        // O fundo da marca no lugar do fundo translúcido do sistema.
        .scrollContentBackground(.hidden)
        .background(Color.brandSurface)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 6) {
                Text(L("Roda de tons"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                KeyWheelView()
                    .frame(maxWidth: 210)
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
        .onChange(of: model.sidebarSelection) { _, _ in
            // Escolher uma lista leva de volta para a coleção, se o dono estava no guia ou nos ajustes.
            // Na aba Decks a tabela fica embaixo dos decks, então ele continua lá.
            if model.tab != .decks { model.tab = .collection }
        }
        .sheet(item: $model.playlistDraft) { current in
            PlaylistEditor(draft: current) { saved in
                model.savePlaylist(
                    id: saved.playlistID, name: saved.name, emoji: saved.emoji,
                    parentID: saved.parentID, isFolder: saved.isFolder)
            }
        }
        .confirmationDialog(
            deleting.map { $0.isFolder ? L("Apagar a pasta “\($0.name)”?") : L("Apagar a playlist “\($0.name)”?") } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { playlist in
            Button(L("Apagar"), role: .destructive) { model.deletePlaylist(id: playlist.id) }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { playlist in
            Text(playlist.isFolder
                ? L("As playlists de dentro também são apagadas. As músicas continuam na coleção.")
                : L("As músicas continuam na coleção."))
        }
    }

    private func fixedRow(_ list: LibraryList, _ title: String, _ icon: String, _ count: Int) -> some View {
        Label(title, systemImage: icon)
            .badge(count)
            .tag(list)
    }

    @ViewBuilder
    private func playlistRow(_ node: PlaylistNode) -> some View {
        let playlist = node.playlist
        Label {
            Text(playlist.name)
        } icon: {
            if playlist.emoji.isEmpty {
                Image(systemName: playlist.isFolder ? "folder" : "music.note.list")
            } else {
                Text(playlist.emoji)
            }
        }
        .badge(playlist.isFolder ? 0 : playlist.trackCount)
        .dropDestination(for: String.self) { payloads, _ in
            guard !playlist.isFolder else { return false }
            let ids = payloads.flatMap(AppModel.trackIDs(fromDragPayload:))
            guard !ids.isEmpty else { return false }
            model.addToPlaylist(ids, playlistID: playlist.id)
            return true
        }
        .contextMenu {
            if playlist.isFolder {
                Button(L("Nova playlist nesta pasta")) { model.playlistDraft = PlaylistDraft(parentID: playlist.id) }
                Button(L("Nova pasta nesta pasta")) { model.playlistDraft = PlaylistDraft(parentID: playlist.id, isFolder: true) }
                Divider()
            }
            Button(L("Renomear…")) {
                model.playlistDraft = PlaylistDraft(
                    playlistID: playlist.id, name: playlist.name, emoji: playlist.emoji,
                    parentID: playlist.parentID, isFolder: playlist.isFolder)
            }
            Menu(L("Mover para")) {
                Button(L("Fora de qualquer pasta")) { model.movePlaylist(id: playlist.id, toFolder: nil) }
                    .disabled(playlist.parentID == nil)
                ForEach(model.folders.filter { $0.id != playlist.id }, id: \.id) { folder in
                    Button(folder.title) { model.movePlaylist(id: playlist.id, toFolder: folder.id) }
                        .disabled(playlist.parentID == folder.id)
                }
            }
            Divider()
            Button(L("Apagar…"), role: .destructive) { deleting = playlist }
        }
    }
}

/// Janela pequena para dar nome e emoji a uma playlist ou pasta.
struct PlaylistEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: PlaylistDraft
    let onSave: (PlaylistDraft) -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.title)
                .font(.headline)
            HStack(spacing: 8) {
                TextField("😀", text: $draft.emoji)
                    .frame(width: 44)
                    .multilineTextAlignment(.center)
                    .onChange(of: draft.emoji) { _, value in
                        // Fica só o último emoji digitado.
                        if value.count > 1, let last = value.last { draft.emoji = String(last) }
                    }
                    .help(L("Emoji (opcional)"))
                TextField(L("Nome"), text: $draft.name)
                    .focused($nameFocused)
                    .onSubmit(save)
            }
            Button(L("Escolher emoji…")) { NSApp.orderFrontCharacterPalette(nil) }
                .buttonStyle(.plain)
                .foregroundStyle(Color.brandAccentText)
            HStack {
                Spacer()
                Button(L("Cancelar"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Salvar"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { nameFocused = true }
    }

    private func save() {
        guard !draft.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onSave(draft)
        dismiss()
    }
}
