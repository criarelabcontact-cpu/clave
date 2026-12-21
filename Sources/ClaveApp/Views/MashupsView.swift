import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// A lista "Mashups favoritos": os pares guardados, com nota, e a exportação das faixas.
struct MashupsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L("Mashups favoritos")).font(.headline)
                Text(L("Dois cliques abrem o par nos decks.")).foregroundStyle(.secondary)
                Spacer()
                Button(L("Exportar faixas…")) { model.mashupToExport = selected }
                    .disabled(selected == nil)
                    .help(L("Entrega o áudio das duas faixas para levar a um programa de produção"))
                Button(L("Tirar dos favoritos")) { model.removeMashups(model.mashupSelection) }
                    .disabled(model.mashupSelection.isEmpty)
                    .help(L("Tira o par desta lista. As músicas continuam na coleção."))
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            Table(model.mashups, selection: $model.mashupSelection) {
                TableColumn(L("Faixa A")) { mashup in Text(Self.name(mashup.trackA)).lineLimit(1) }
                TableColumn(L("Faixa B")) { mashup in Text(Self.name(mashup.trackB)).lineLimit(1) }
                TableColumn(L("Tons")) { mashup in Text(Self.keys(mashup)).monospacedDigit() }
                    .width(min: 80, ideal: 130, max: 180)
                TableColumn("BPM") { mashup in
                    Text((mashup.masterBPM ?? mashup.trackA.bpm).map { String(Int($0.rounded())) } ?? "—").monospacedDigit()
                }
                .width(min: 44, ideal: 54, max: 70)
                TableColumn(L("Nota")) { mashup in StarRating(rating: mashup.rating) { model.setMashupRating($0, for: mashup) } }
                    .width(min: 86, ideal: 92, max: 110)
            }
            .contextMenu(forSelectionType: Int64.self) { ids in
                if let mashup = model.mashups.first(where: { ids.contains($0.id) }) {
                    Button(L("Abrir nos decks")) { model.openMashup(mashup) }
                    Button(L("Exportar faixas…")) { model.mashupToExport = mashup }
                    Divider()
                }
                if !ids.isEmpty {
                    Button(L("Tirar dos favoritos"), role: .destructive) { model.removeMashups(ids) }
                }
            } primaryAction: { ids in
                if let mashup = model.mashups.first(where: { ids.contains($0.id) }) { model.openMashup(mashup) }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if model.mashups.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "star").font(.system(size: 28)).foregroundStyle(.tertiary)
                        Text(L("Nenhum mashup salvo ainda")).font(.headline)
                        Text(L("Na aba Decks, teste uma ideia e clique em Salvar mashup.")).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// O mashup selecionado, quando é um só.
    private var selected: Mashup? {
        model.mashupSelection.count == 1 ? model.mashups.first { model.mashupSelection.contains($0.id) } : nil
    }

    static func name(_ track: Track) -> String {
        track.artist.isEmpty ? track.title : "\(track.artist) – \(track.title)"
    }

    /// "12A + 5A → 12A".
    static func keys(_ mashup: Mashup) -> String {
        func text(_ track: Track, _ shift: Int) -> String {
            guard let key = track.key else { return "—" }
            return shift == 0 ? key.code : "\(key.code) → \(MixMath.transposed(key, by: shift).code)"
        }
        return "\(text(mashup.trackA, mashup.shiftA)) + \(text(mashup.trackB, mashup.shiftB))"
    }
}

/// Cinco estrelas; clicar na mesma estrela de novo tira a nota.
struct StarRating: View {
    let rating: Int
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { value in
                Image(systemName: value <= rating ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(value <= rating ? Color.brandAccentText : Color.secondary.opacity(0.5))
                    .contentShape(Rectangle())
                    .onTapGesture { onChange(value) }
            }
        }
        .help(rating == 0 ? L("Sem nota") : L("Nota \(rating) de 5"))
        .accessibilityLabel(rating == 0 ? L("Sem nota") : L("Nota \(rating) de 5"))
    }
}

/// A janela "Exportar faixas": o áudio das duas faixas de um mashup, para arrastar, copiar ou salvar numa pasta.
struct MashupExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let mashup: Mashup
    @State private var adjusted = false
    @State private var files: [URL] = []
    @State private var preparing = false
    @State private var message: String?
    /// O resultado de "Salvar numa pasta" ou de "Copiar", dito aqui mesmo (a barra de status fica atrás da janela).
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Exportar faixas")).font(.title3.weight(.semibold))
            Text(L("O áudio das duas faixas deste mashup, para você terminar o mashup num programa de produção. Arraste cada uma para fora, copie, ou salve as duas numa pasta. Os arquivos originais não são alterados."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    row("A", MashupsView.name(mashup.trackA), files.first)
                    Divider()
                    row("B", MashupsView.name(mashup.trackB), files.count > 1 ? files[1] : nil)
                }
                .padding(4)
            }

            Toggle(L("Já no BPM e no tom do mashup (WAV)"), isOn: $adjusted)
                .help(L("O Clave grava cópias novas das duas faixas, já ajustadas. Demora alguns segundos e ocupa cerca de 10 MB por minuto de música."))
            if adjusted, !files.isEmpty {
                Text(L("As cópias ajustadas ficam numa pasta temporária até você fechar o Clave. Para guardar de vez, use Salvar numa pasta."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if preparing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(adjusted ? L("Preparando as versões ajustadas…") : L("Conferindo os arquivos…")).foregroundStyle(.secondary)
                }
            }
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result {
                Text(result)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button(L("Copiar as duas")) {
                    model.copyToClipboard(files)
                    result = L("As duas faixas foram copiadas. Cole no Finder ou no programa de produção.")
                    message = nil
                }
                .disabled(files.count < 2 || preparing)
                Button(L("Salvar numa pasta…")) {
                    guard let saved = model.chooseFolderAndSave(files) else { return }
                    // Deu certo: frase discreta. Não deu (falta de espaço, arquivo sumido): aviso em laranja.
                    result = saved.ok ? saved.text : nil
                    message = saved.ok ? nil : saved.text
                }
                .disabled(files.isEmpty || preparing)
                Spacer()
                Button(L("Fechar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task(id: adjusted) { await prepare() }
    }

    private func row(_ letter: String, _ title: String, _ url: URL?) -> some View {
        HStack(spacing: 8) {
            Text(letter)
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .foregroundStyle(Color.brandOnColor)
                .background(letter == "A" ? Color.brandDeckA : Color.brandDeckB, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                Text(url?.lastPathComponent ?? "—")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let url {
                Image(systemName: "hand.draw")
                    .foregroundStyle(.secondary)
                    .help(L("Arraste esta linha para o Finder ou para outro programa"))
                Button(L("Copiar")) {
                    model.copyToClipboard([url])
                    result = L("Faixa \(letter) copiada. Cole no Finder ou no programa de produção.")
                    message = nil
                }
                .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onDrag { url.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
    }

    private func prepare() async {
        let wanted = adjusted
        preparing = true
        message = nil
        result = nil
        // Enquanto as versões novas não ficam prontas, não há o que arrastar ou copiar.
        files = []
        // As levas anteriores ficam no disco até o app fechar: uma delas pode já ter sido arrastada ou copiada.
        let outcome: Result<[URL], Error>
        do {
            outcome = .success(try await model.mashupFiles(mashup, adjusted: wanted))
        } catch {
            outcome = .failure(error)
        }
        // O dono mudou a opção enquanto esta leva era feita: o resultado dela não vale mais.
        guard !Task.isCancelled, wanted == adjusted else { return }
        switch outcome {
        case .success(let urls): files = urls
        case .failure(let error): message = MashupExport.userMessage(error)
        }
        preparing = false
    }
}
