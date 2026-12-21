import ClaveLanguage
import ClaveStems
import SwiftUI

/// A janela que entrega uma ou mais partes da faixa de um deck: arrastar, copiar ou salvar numa pasta.
struct StemExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: StemExportRequest
    @State private var files: [URL] = []
    @State private var preparing = true
    @State private var message: String?
    /// O resultado de "Salvar numa pasta" ou de "Copiar", dito aqui mesmo (a barra de status fica atrás da janela).
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.kinds.count == 1 ? L("Exportar \(request.kinds[0].label.lowercased())") : L("Exportar stems"))
                .font(.title3.weight(.semibold))
            Text(L("As partes da faixa do deck \(request.deck.letter) em arquivos WAV, no andamento e no tom originais. Arraste para outro programa, copie, ou salve numa pasta. O arquivo original não é alterado."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(request.kinds.enumerated()), id: \.offset) { index, kind in
                        if index > 0 { Divider() }
                        row(kind, index < files.count ? files[index] : nil)
                    }
                }
                .padding(4)
            }

            if preparing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(request.kinds.count == 1 ? L("Gravando o arquivo…") : L("Gravando os arquivos…")).foregroundStyle(.secondary)
                }
            } else if !files.isEmpty {
                Text(L("As cópias ficam numa pasta temporária até você fechar o Clave. Para guardar de vez, use Salvar numa pasta."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                if request.kinds.count > 1 {
                    Button(L("Copiar todas")) {
                        model.copyToClipboard(files)
                        result = L("As partes foram copiadas. Cole no Finder ou no programa de produção.")
                        message = nil
                    }
                    .disabled(files.count < request.kinds.count || preparing)
                }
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
        .task { await prepare() }
    }

    private func row(_ kind: StemKind, _ url: URL?) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(StemPalette.color(for: kind))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.label).lineLimit(1)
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
                    result = L("\(kind.label) copiada. Cole no Finder ou no programa de produção.")
                    message = nil
                }
                .controlSize(.small)
                .accessibilityLabel(L("Copiar \(kind.label.lowercased())"))
            }
        }
        .contentShape(Rectangle())
        .onDrag { url.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
    }

    private func prepare() async {
        preparing = true
        message = nil
        result = nil
        files = []
        do {
            files = try await model.stemFiles(request)
        } catch {
            message = MashupExport.userMessage(error)
        }
        preparing = false
    }
}
