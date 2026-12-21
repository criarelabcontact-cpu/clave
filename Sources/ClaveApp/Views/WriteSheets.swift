import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// Os nomes das opções de gravação, em português, usados nos Ajustes e na confirmação.
enum WriteWording {
    static func title(_ content: WriteContent) -> String {
        switch content {
        case .key: return L("Só o tom")
        case .energy: return L("Só a energia")
        case .keyEnergy: return L("Tom e energia")
        case .keyBpmEnergy: return L("Tom, BPM e energia")
        }
    }

    static func title(_ position: WritePosition) -> String {
        switch position {
        case .beforeArtist: return L("Antes do artista")
        case .beforeTitle: return L("Antes do título")
        case .afterTitle: return L("Depois do título")
        case .beforeComment: return L("Antes do comentário")
        case .replaceComment: return L("No lugar do comentário")
        }
    }

    static func title(_ field: EnergyField) -> String {
        switch field {
        case .none: return L("Não gravar")
        case .beforeGrouping: return L("Antes do agrupamento")
        case .replaceLabel: return L("No lugar da gravadora")
        }
    }

    static func title(_ style: CoverStyle) -> String {
        switch style {
        case .original: return L("Manter a capa original")
        case .decorative: return L("Decorativa")
        case .light: return L("Capa clara")
        case .dark: return L("Capa escura")
        case .keyEnergy: return L("Tom e energia")
        }
    }

    /// O texto de exemplo, com uma faixa em 6A, 124 BPM e energia 6.
    static func example(_ settings: WriteSettings, display: KeyDisplay) -> String {
        TagPlanner.stamp(key: MusicalKey(code: "6A"), bpm: 124, energy: 6, settings: settings, display: display)
    }

    /// Uma frase com tudo o que vai ser escrito, para a confirmação.
    static func summary(_ settings: WriteSettings, display: KeyDisplay) -> String {
        var parts = [L("o texto \u{201C}\(example(settings, display: display))\u{201D} \(title(settings.position).lowercased())")]
        if settings.writeKeyField { parts.append(L("o campo de tom")) }
        if settings.writeBpmField { parts.append(L("o campo de BPM")) }
        switch settings.energyField {
        case .none: break
        case .beforeGrouping: parts.append(L("a energia antes do agrupamento"))
        case .replaceLabel: parts.append(L("a energia no lugar da gravadora"))
        }
        if settings.coverStyle != .original { parts.append(L("a capa com o tom")) }
        guard parts.count > 1 else { return parts[0] }
        return parts.dropLast().joined(separator: ", ") + L(" e ") + parts[parts.count - 1]
    }
}

/// Fecha o campo de texto que estiver aberto (para o que foi digitado ser salvo) e só então faz a ação.
/// Um botão não tira o cursor do campo; sem isto, "Gravar" sairia sem o texto que ainda estava sendo digitado.
@MainActor
func afterEndingEdits(_ action: @escaping @MainActor () -> Void) {
    NSApp.keyWindow?.makeFirstResponder(nil)
    DispatchQueue.main.async { action() }
}

/// A confirmação antes de gravar, o resultado quando algo falha e a prévia da limpeza de tags.
struct WriteFlowSheets: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        let count = model.pendingWriteRequest?.count ?? 0
        content
            .alert(
                count == 1 ? L("Gravar em 1 arquivo de música?") : L("Gravar em \(count) arquivos de música?"),
                // O aviso só mostra o pedido; quem confirma ou cancela são os botões. Fechar o aviso não
                // mexe no pedido, senão o fechamento que vem depois do clique em Gravar o desfaria.
                isPresented: Binding(get: { model.pendingWriteRequest != nil }, set: { _ in })
            ) {
                Button(L("Gravar")) { model.startWrite() }
                Button(L("Cancelar"), role: .cancel) { model.cancelWriteRequest() }
            } message: {
                Text(L("O Clave vai escrever \(WriteWording.summary(model.writeSettings, display: model.keyDisplay)), mais o que você editou à mão. Se o arquivo já tiver um texto de tom de outro programa (como \u{201C}6A - \u{201D} na frente do artista), ele é trocado pelo novo.")
                    + "\n\n"
                    + L("Cada arquivo é gravado numa cópia. O áudio da cópia é conferido com o do original e só então a cópia entra no lugar dele. Se algo não bater, o arquivo fica como estava."))
            }
            .sheet(isPresented: Binding(get: { model.writeReport != nil }, set: { if !$0 { model.writeReport = nil } })) {
                WriteReportSheet(failures: model.writeReport ?? []) { model.writeReport = nil }
            }
            .sheet(isPresented: Binding(get: { model.cleanupProposals != nil }, set: { if !$0 { model.cleanupProposals = nil } })) {
                CleanupSheet(proposals: model.cleanupProposals ?? [])
            }
    }
}

/// As faixas que não foram gravadas, com o motivo de cada uma.
private struct WriteReportSheet: View {
    let failures: [WriteOutcome]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(failures.count == 1 ? L("1 faixa não foi gravada") : L("\(failures.count) faixas não foram gravadas"))
                .font(.title3.weight(.semibold))
            Text(L("Os arquivos destas faixas ficaram como estavam. Elas continuam em A gravar nos arquivos."))
                .foregroundStyle(.secondary)
            List(failures) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.title).lineLimit(1)
                    if case .failed(let reason) = failure.result {
                        Text(reason).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minHeight: 180)
            HStack {
                Spacer()
                Button(L("Fechar"), action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 380)
    }
}

/// O antes e o depois de cada limpeza, com uma caixa para o dono decidir.
private struct CleanupSheet: View {
    @Environment(AppModel.self) private var model
    let proposals: [CleanupProposal]
    @State private var accepted: Set<String> = []
    @State private var started = false

    private static func fieldName(_ field: TrackField) -> String {
        switch field {
        case .title: return L("Título")
        case .artist: return L("Artista")
        case .album: return L("Álbum")
        case .comment: return L("Comentário")
        default: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Limpar tags"))
                .font(.title3.weight(.semibold))
            Text(L("Desmarque o que não quiser mudar. A limpeza fica no Clave e vai para os arquivos quando você gravar."))
                .foregroundStyle(.secondary)
            List(proposals) { proposal in
                Toggle(isOn: Binding(
                    get: { accepted.contains(proposal.id) },
                    set: { isOn in
                        if isOn { accepted.insert(proposal.id) } else { accepted.remove(proposal.id) }
                    })
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.fieldName(proposal.field)).font(.caption).foregroundStyle(.secondary)
                        Text(proposal.before).strikethrough().foregroundStyle(.secondary).lineLimit(2)
                        Text(proposal.after.isEmpty ? L("(fica vazio)") : proposal.after).lineLimit(2)
                    }
                }
            }
            .frame(minHeight: 240)
            HStack {
                Button(L("Marcar todas")) { accepted = Set(proposals.map(\.id)) }
                Button(L("Desmarcar todas")) { accepted = [] }
                Spacer()
                Button(L("Cancelar"), role: .cancel) { model.cleanupProposals = nil }
                Button(accepted.count == 1 ? L("Aplicar 1 limpeza") : L("Aplicar \(accepted.count) limpezas")) {
                    model.applyCleanup(accepted)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(accepted.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 620, height: 480)
        .onAppear {
            guard !started else { return }
            started = true
            accepted = Set(proposals.map(\.id))
        }
    }
}
