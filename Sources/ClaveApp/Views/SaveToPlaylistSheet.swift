import ClaveLanguage
import ClaveLibrary
import SwiftUI

/// A janela "Salvar na playlist" do modo DJ Mix: escolher uma playlist que já existe ou criar uma nova.
struct SaveToPlaylistSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var choice: Int64?
    @State private var name = ""
    @State private var emoji = ""

    var body: some View {
        let decks = model.decks
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Salvar na playlist")).font(.title3.weight(.semibold))
            Text(L("A faixa do deck A e a do deck B entram no fim da playlist, nessa ordem. Em seguida a faixa do deck B passa para o deck A e chegam ideias para a próxima: assim você monta o set faixa a faixa."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let first = decks.state(.a).track, let second = decks.state(.b).track {
                Text("\(MashupsView.name(first))  →  \(MashupsView.name(second))")
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
            }
            Picker(L("Onde"), selection: $creating) {
                Text(L("Numa playlist que já existe")).tag(false)
                Text(L("Numa playlist nova")).tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            if creating {
                HStack(spacing: 8) {
                    TextField("😀", text: $emoji)
                        .frame(width: 44)
                        .multilineTextAlignment(.center)
                        .onChange(of: emoji) { _, value in
                            if value.count > 1, let last = value.last { emoji = String(last) }
                        }
                        .help(L("Emoji (opcional)"))
                    TextField(L("Nome da playlist"), text: $name)
                        .onSubmit(save)
                }
            } else if model.flatPlaylists.isEmpty {
                Text(L("Ainda não há nenhuma playlist. Escolha “Numa playlist nova”."))
                    .foregroundStyle(.secondary)
            } else {
                List(model.flatPlaylists, id: \.id, selection: $choice) { playlist in
                    Text(playlist.title)
                }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            HStack {
                Spacer()
                Button(L("Cancelar"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Salvar"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(creating ? name.trimmingCharacters(in: .whitespaces).isEmpty : choice == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { creating = model.flatPlaylists.isEmpty }
    }

    private func save() {
        let saved: Bool
        if creating {
            saved = model.decks.saveToNewPlaylist(name: name, emoji: emoji) != nil
        } else if let choice {
            saved = model.decks.saveToPlaylist(choice)
        } else {
            saved = false
        }
        if saved { dismiss() }
    }
}
