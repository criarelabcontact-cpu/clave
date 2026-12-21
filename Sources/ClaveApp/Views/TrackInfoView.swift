import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// O painel "Dados da música": edita a faixa selecionada, ou várias de uma vez.
struct TrackInfoView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let tracks = model.selectedTracks
        Group {
            if tracks.isEmpty {
                ContentUnavailableView(
                    L("Dados da música"), systemImage: "info.circle",
                    description: Text(L("Selecione uma faixa na tabela para ver e editar os dados dela. Selecione várias para editar todas de uma vez.")))
            } else if tracks.count == 1 {
                single(tracks[0])
            } else {
                several(tracks)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func textEdit(_ path: WritableKeyPath<TrackEdit, String?>, _ value: String) -> TrackEdit {
        var edit = TrackEdit()
        edit[keyPath: path] = value
        return edit
    }

    // MARK: - Uma faixa

    private func single(_ track: Track) -> some View {
        // As edições vão para a faixa que o painel está mostrando, mesmo que a seleção mude antes de salvar.
        let ids = [track.id]
        return Form {
            Section(L("Dados da música")) {
                CommitField(label: L("Título"), value: track.title) { model.applyEdit(textEdit(\.title, $0), to: ids) }
                CommitField(label: L("Artista"), value: track.artist) { model.applyEdit(textEdit(\.artist, $0), to: ids) }
                CommitField(label: L("Álbum"), value: track.album) { model.applyEdit(textEdit(\.album, $0), to: ids) }
                CommitField(label: L("Gênero"), value: track.genre) { model.applyEdit(textEdit(\.genre, $0), to: ids) }
                CommitField(label: L("Comentário"), value: track.comment) { model.applyEdit(textEdit(\.comment, $0), to: ids) }
            }
            Section {
                keyRow(track)
                energyRow(track)
                bpmRow(track)
            } header: {
                Text(L("Tom, energia e BPM"))
            } footer: {
                Text(L("Valores mudados à mão não são trocados quando a faixa é analisada de novo."))
                    .foregroundStyle(.secondary)
            }
            Section(L("Arquivo")) {
                LabeledContent(L("Nome"), value: track.url.lastPathComponent)
                if model.isMissing(track) {
                    Label(L("Arquivo não encontrado"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if track.pendingWrite {
                    Label(L("Há alterações ainda não gravadas no arquivo"), systemImage: "circle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                } else {
                    Label(L("O arquivo está em dia"), systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                InfoActions(ids: [track.id])
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color.brandSurface)
        .id(track.id)
    }

    @ViewBuilder
    private func keyRow(_ track: Track) -> some View {
        Picker(L("Tom"), selection: Binding<MusicalKey?>(
            get: { track.key },
            set: { new in
                guard let new else { return }
                var edit = TrackEdit()
                edit.key = new
                model.applyEdit(edit, to: [track.id])
            })
        ) {
            if track.key == nil { Text("—").tag(MusicalKey?.none) }
            ForEach(MusicalKey.all.sorted { $0.wheelOrder < $1.wheelOrder }, id: \.self) { key in
                Text("\(key.code) · \(key.name)").tag(Optional(key))
            }
        }
        if track.manualFields.contains(.key) {
            resetButton(L("Voltar ao tom achado pela análise"), detected: model.detectedValues(for: track.id).key?.code, field: .key, id: track.id)
        }
    }

    @ViewBuilder
    private func energyRow(_ track: Track) -> some View {
        Picker(L("Energia"), selection: Binding<Int?>(
            get: { track.energy },
            set: { new in
                guard let new else { return }
                var edit = TrackEdit()
                edit.energy = new
                model.applyEdit(edit, to: [track.id])
            })
        ) {
            if track.energy == nil { Text("—").tag(Int?.none) }
            ForEach(1...10, id: \.self) { level in
                Text("\(level)").tag(Optional(level))
            }
        }
        if track.manualFields.contains(.energy) {
            resetButton(L("Voltar à energia achada pela análise"), detected: model.detectedValues(for: track.id).energy.map(String.init), field: .energy, id: track.id)
        }
    }

    @ViewBuilder
    private func bpmRow(_ track: Track) -> some View {
        HStack {
            CommitField(label: "BPM", value: track.bpm.map(Self.bpmText) ?? "") { text in
                guard let bpm = Double(text.replacingOccurrences(of: ",", with: ".")) else { return }
                setBpm(bpm, track.id)
            }
            Button("÷2") { if let bpm = track.bpm { setBpm(bpm / 2, track.id) } }
                .help(L("Metade do BPM"))
            Button("×2") { if let bpm = track.bpm { setBpm(bpm * 2, track.id) } }
                .help(L("Dobro do BPM"))
        }
        .disabled(track.state != .ready && track.bpm == nil)
        if track.manualFields.contains(.bpm) {
            resetButton(L("Voltar ao BPM achado pela análise"), detected: model.detectedValues(for: track.id).bpm.map(Self.bpmText), field: .bpm, id: track.id)
        }
    }

    private func setBpm(_ bpm: Double, _ id: Int64) {
        var edit = TrackEdit()
        edit.bpm = bpm
        model.applyEdit(edit, to: [id])
    }

    static func bpmText(_ bpm: Double) -> String {
        bpm == bpm.rounded() ? String(Int(bpm)) : String(format: "%.1f", bpm).replacingOccurrences(of: ".", with: ",")
    }

    private func resetButton(_ title: String, detected: String?, field: TrackField, id: Int64) -> some View {
        Button(detected.map { "\(title) (\($0))" } ?? title) { model.resetToDetected(field, for: [id]) }
            .buttonStyle(.plain)
            .foregroundStyle(Color.brandAccentText)
            .font(.callout)
    }

    // MARK: - Várias faixas

    private func several(_ tracks: [Track]) -> some View {
        let ids = tracks.map(\.id)
        return Form {
            Section {
                CommitField(label: L("Artista"), value: common(tracks, \.artist), placeholder: mixed(tracks, \.artist)) { model.applyEdit(textEdit(\.artist, $0), to: ids) }
                CommitField(label: L("Álbum"), value: common(tracks, \.album), placeholder: mixed(tracks, \.album)) { model.applyEdit(textEdit(\.album, $0), to: ids) }
                CommitField(label: L("Gênero"), value: common(tracks, \.genre), placeholder: mixed(tracks, \.genre)) { model.applyEdit(textEdit(\.genre, $0), to: ids) }
                CommitField(label: L("Comentário"), value: common(tracks, \.comment), placeholder: mixed(tracks, \.comment)) { model.applyEdit(textEdit(\.comment, $0), to: ids) }
            } header: {
                Text(L("\(tracks.count) faixas selecionadas"))
            } footer: {
                Text(L("O que você digitar vale para todas as faixas selecionadas. Campo em branco não muda nada."))
                    .foregroundStyle(.secondary)
            }
            Section(L("Arquivos")) {
                let pending = tracks.filter(\.pendingWrite).count
                Text(pending == 0 ? L("Os arquivos estão em dia.") : L("\(pending) com alterações ainda não gravadas."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                InfoActions(ids: Set(tracks.map(\.id)))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color.brandSurface)
        .id(tracks.map(\.id))
    }

    /// O valor que todas as faixas têm em comum, ou vazio se elas diferem.
    private func common(_ tracks: [Track], _ path: KeyPath<Track, String>) -> String {
        let values = Set(tracks.map { $0[keyPath: path] })
        return values.count == 1 ? values.first ?? "" : ""
    }

    private func mixed(_ tracks: [Track], _ path: KeyPath<Track, String>) -> String {
        Set(tracks.map { $0[keyPath: path] }).count > 1 ? L("(vários)") : ""
    }
}

/// Campo de texto que só salva quando o dono confirma (Enter) ou sai do campo.
private struct CommitField: View {
    let label: String
    let value: String
    var placeholder = ""
    let commit: (String) -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $draft, prompt: Text(placeholder))
            .focused($focused)
            .onSubmit(send)
            .onChange(of: focused) { _, isFocused in
                if !isFocused { send() }
            }
            .onChange(of: value, initial: true) { _, new in
                draft = new
            }
            // Trocar de faixa ou fechar o painel no meio da digitação também salva.
            .onDisappear(perform: send)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if text != value { commit(text) }
    }
}

/// Os botões do pé do painel: gravar nos arquivos e limpar tags.
struct InfoActions: View {
    @Environment(AppModel.self) private var model
    let ids: Set<Int64>

    var body: some View {
        HStack {
            Button(ids.count == 1 ? L("Gravar no arquivo…") : L("Gravar nos arquivos…")) {
                afterEndingEdits { model.requestWrite(ids) }
            }
            .disabled(model.isWriting)
            .help(L("Escreve tom, BPM, energia e as suas edições dentro do arquivo de música"))
            Button(L("Limpar tags…")) {
                afterEndingEdits { model.proposeCleanup(ids) }
            }
                .help(L("Procura propaganda de site e numeração no título"))
        }
    }
}
