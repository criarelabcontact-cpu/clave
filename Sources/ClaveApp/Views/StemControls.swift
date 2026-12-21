import ClaveLanguage
import ClaveStems
import SwiftUI

/// A linha de stems de um deck: o menu "Stems" e um controle de nível para cada parte da faixa.
/// Enquanto a separação não termina, a linha diz em que pé ela está.
struct StemRow: View {
    @Environment(AppModel.self) private var model
    let deck: DeckID

    var body: some View {
        let state = model.decks.state(deck)
        HStack(spacing: 8) {
            StemMenu(deck: deck)
            switch state.stemStatus {
            case .ready:
                ForEach(StemKind.allCases, id: \.self) { kind in level(kind, state) }
            case .waiting:
                progress(L("Stems na fila…"), value: nil)
            case .separating(let value):
                progress(L("Separando os stems… \(Int((value * 100).rounded())) %"), value: value)
            case .idle:
                note(L("Stems ainda não separados."))
                Button(L("Separar")) { model.decks.separateStems(deck) }
                    .help(L("Separa esta faixa em voz, melodia, baixo e bateria"))
            case .failed(let text):
                note(text)
                Button(L("Tentar de novo")) { model.decks.separateStems(deck) }
            case .unavailable(let text):
                note(text)
            case .none:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .frame(height: 30)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help(text)
    }

    private func progress(_ text: String, value: Double?) -> some View {
        HStack(spacing: 6) {
            if let value {
                ProgressView(value: value)
                    .tint(Color.brandAccent)
                    .frame(width: 90)
                    .accessibilityLabel(L("Separação dos stems do deck \(deck.letter)"))
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .help(L("O Clave está separando a faixa em voz, melodia, baixo e bateria. O deck já pode tocar; os controles aparecem quando terminar."))
    }

    /// O nome da parte (clicar liga ou desliga) e, embaixo, o nível dela.
    private func level(_ kind: StemKind, _ state: DeckState) -> some View {
        let enabled = state.stemEnabled[kind.rawValue]
        let color = StemPalette.color(for: kind)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                model.decks.setStemEnabled(!enabled, kind, for: deck)
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(enabled ? color : Color.clear)
                        .overlay(Circle().stroke(color, lineWidth: 1.5))
                        .frame(width: 8, height: 8)
                    Text(kind.label)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(enabled ? Color.primary : Color.secondary)
                        .strikethrough(!enabled)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(enabled ? L("Tirar \(kind.label.lowercased()) da mistura") : L("Pôr \(kind.label.lowercased()) de volta na mistura"))
            .accessibilityLabel(L("\(kind.label) do deck \(deck.letter)"))
            .accessibilityValue(enabled ? L("na mistura") : L("fora da mistura"))
            Slider(
                value: Binding(
                    get: { state.stemLevels[kind.rawValue] },
                    set: { model.decks.setStemLevel($0, kind, for: deck) }),
                in: 0...1)
                .controlSize(.mini)
                .tint(color)
                .disabled(!enabled)
                .help(L("Nível de \(kind.label.lowercased()) no deck \(deck.letter)"))
                .accessibilityLabel(L("Nível de \(kind.label.lowercased()) do deck \(deck.letter)"))
        }
        .frame(minWidth: 52, maxWidth: 96)
    }
}

/// O menu "Stems" de um deck: quais partes entram na mistura, atalhos e exportação.
struct StemMenu: View {
    @Environment(AppModel.self) private var model
    let deck: DeckID

    var body: some View {
        let state = model.decks.state(deck)
        Menu {
            StemMenuItems(model: model, deck: deck)
        } label: {
            Label(L("Stems"), systemImage: "square.stack.3d.up")
        }
        .fixedSize()
        .disabled(state.track == nil)
        .help(L("Escolher quais partes da faixa entram na mistura e exportar uma parte"))
        .accessibilityLabel(L("Stems do deck \(deck.letter)"))
    }
}

/// Os itens do menu Stems. São os mesmos no botão do deck e no menu Decks da barra de menus.
struct StemMenuItems: View {
    let model: AppModel?
    let deck: DeckID

    var body: some View {
        let state = model?.decks.state(deck) ?? DeckState()
        let ready = state.stemStatus == .ready
        ForEach(StemKind.allCases, id: \.self) { kind in
            let enabled = state.stemEnabled[kind.rawValue]
            Button(enabled ? "✓ \(kind.label)" : "    \(kind.label)") {
                model?.decks.setStemEnabled(!enabled, kind, for: deck)
            }
            .disabled(!ready)
        }
        Divider()
        Button(L("Todas as partes")) { model?.decks.applyStemPreset(.all, for: deck) }.disabled(!ready)
        Button(L("Só a voz")) { model?.decks.applyStemPreset(.onlyVoice, for: deck) }.disabled(!ready)
        Button(L("Sem a voz")) { model?.decks.applyStemPreset(.withoutVoice, for: deck) }.disabled(!ready)
        Button(L("Só a bateria")) { model?.decks.applyStemPreset(.onlyDrums, for: deck) }.disabled(!ready)
        Button(L("Sem a bateria")) { model?.decks.applyStemPreset(.withoutDrums, for: deck) }.disabled(!ready)
        Divider()
        Menu(L("Exportar parte")) {
            ForEach(StemKind.allCases, id: \.self) { kind in
                Button("\(kind.label)…") { model?.stemExport = StemExportRequest(deck: deck, kinds: [kind]) }
            }
            Divider()
            Button(L("As quatro partes…")) { model?.stemExport = StemExportRequest(deck: deck, kinds: StemKind.allCases) }
        }
        .disabled(!ready)
        if state.stemStatus == .idle || isFailed(state.stemStatus) {
            Divider()
            Button(L("Separar agora")) { model?.decks.separateStems(deck) }
        }
    }

    private func isFailed(_ status: StemStatus) -> Bool {
        if case .failed = status { return true }
        return false
    }
}
