import ClaveLanguage
import ClaveLibrary
import SwiftUI

/// As janelas de levar cues e playlists para outros programas de DJ.
struct ExportSheets: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .sheet(isPresented: $model.showRekordboxSheet) {
                RekordboxSheet()
            }
            .alert(
                L("Gravar os cues do Serato dentro dos arquivos?"),
                // Como na gravação de tags: quem confirma ou cancela são os botões.
                isPresented: Binding(get: { model.pendingSeratoRequest }, set: { _ in })
            ) {
                Button(L("Gravar")) { model.startSeratoCues() }
                Button(L("Cancelar"), role: .cancel) { model.pendingSeratoRequest = false }
            } message: {
                let files = model.selection.isEmpty
                    ? L("O Clave vai gravar os cues como hot cues do Serato dentro dos arquivos MP3 e AIFF da coleção.")
                    : L("O Clave vai gravar os cues como hot cues do Serato dentro dos arquivos MP3 e AIFF selecionados.")
                Text(files + " "
                    + L("Arquivo que já tem marcações do Serato fica de fora; na prática, isso inclui toda música que o Serato já analisou.")
                    + "\n\n"
                    + L("Isto foi feito pela descrição pública do formato e não foi conferido no Serato de verdade. A gravação usa a mesma conferência das tags: cópia, áudio conferido e só então a troca do arquivo."))
            }
            .alert(L("Serato e Traktor"), isPresented: Binding(get: { model.otherDJMessage != nil && !model.showRekordboxSheet }, set: { if !$0 { model.otherDJMessage = nil } })) {
                Button("OK") { model.otherDJMessage = nil }
            } message: {
                Text(model.otherDJMessage ?? "")
            }
    }
}

/// Exportar para o rekordbox: escolher a coleção exportada, ver o que vai e salvar o XML.
struct RekordboxSheet: View {
    @Environment(AppModel.self) private var model

    private static var steps: [String] {
        [
            L("Antes de tudo, faça o backup da biblioteca pelo rekordbox (Arquivo → Biblioteca → Fazer backup da biblioteca)."),
            L("Nas Preferências do rekordbox, em Avançado → Banco de dados → rekordbox xml, aponte a Biblioteca importada (Imported Library) para o arquivo salvo pelo Clave."),
            L("Em Preferências → Visualização → Layout, marque rekordbox xml para ele aparecer na lista da esquerda."),
            L("Na lista da esquerda, abra rekordbox xml → Playlists → Clave Cues, selecione as faixas, clique com o botão direito e escolha Importar para a coleção."),
            L("Para trazer as playlists do Clave, arraste a pasta Clave (dentro de rekordbox xml → Playlists) para a sua lista de playlists."),
            L("Confira numa faixa MP3 e numa WAV se o tom e os cues apareceram."),
            L("Se depois você mexer em cues no rekordbox e quiser exportar de novo pelo Clave, exporte antes a coleção outra vez."),
        ]
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Exportar para o rekordbox"))
                .font(.title3.weight(.semibold))
            Text(L("O Clave não mexe no rekordbox. Ele gera um arquivo XML com os cues, o tom e as playlists, e é você quem importa esse arquivo lá."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // O miolo rola, para a janela caber em telas baixas e os botões ficarem sempre à vista.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
            GroupBox(L("1. A sua coleção exportada do rekordbox")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("No rekordbox, use Arquivo → Exportar coleção em formato xml. É por esse arquivo que o Clave sabe quais faixas já têm cues e qual é a grade de batidas de cada uma."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L("Escolher o XML…")) { model.chooseRekordboxXML() }
                        Text(model.rekordboxXMLName ?? L("Nenhum arquivo escolhido"))
                            .foregroundStyle(model.rekordboxXMLName == nil ? .secondary : .primary)
                            .lineLimit(1)
                        if let date = model.rekordboxXMLDate {
                            Text(L("exportado em \(date.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: Localizer.shared.language.locale)))"))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    if let warning = model.rekordboxWarning {
                        Text(warning)
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox(L("2. O que levar")) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(L("Cues como"), selection: $model.exportSettings.rekordbox.cueKind) {
                        Text(L("Hot cues (botões A a H)")).tag(RekordboxCueKind.hot)
                        Text(L("Cues de memória")).tag(RekordboxCueKind.memory)
                        Text(L("Os dois")).tag(RekordboxCueKind.both)
                    }
                    .pickerStyle(.segmented)
                    Toggle(L("Levar também as playlists do Clave"), isOn: $model.exportSettings.rekordbox.includePlaylists)
                    Toggle(L("Substituir os cues que já existem no rekordbox"), isOn: $model.exportSettings.rekordbox.replaceExistingCues)
                    if model.exportSettings.rekordbox.replaceExistingCues {
                        Text(L("Ao importar, os cues que você marcou no rekordbox nessas faixas serão trocados pelos do Clave. Loops ficam."))
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            if let preview = model.rekordboxPreview {
                GroupBox(L("3. O que vai no arquivo")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.line(preview.exported, L("faixa entra na playlist Clave Cues"), L("faixas entram na playlist Clave Cues")))
                        if preview.newToRekordbox > 0 {
                            Text(Self.line(preview.newToRekordbox, L("delas ainda não está no rekordbox e entra como faixa nova"), L("delas ainda não estão no rekordbox e entram como faixas novas")))
                                .foregroundStyle(.secondary)
                        }
                        if preview.keptExistingCues > 0 {
                            Text(Self.line(preview.keptExistingCues, L("faixa fica de fora porque já tem cue no rekordbox"), L("faixas ficam de fora porque já têm cue no rekordbox")))
                                .foregroundStyle(.secondary)
                        }
                        if preview.withoutCues > 0 {
                            Text(Self.line(preview.withoutCues, L("faixa do Clave não tem cues"), L("faixas do Clave não têm cues")))
                                .foregroundStyle(.secondary)
                        }
                        if preview.unsupportedFormat > 0 {
                            Text(Self.line(preview.unsupportedFormat, L("faixa em OGG fica de fora: o rekordbox não lê esse formato"), L("faixas em OGG ficam de fora: o rekordbox não lê esse formato")))
                                .foregroundStyle(.secondary)
                        }
                        if preview.playlists > 0 {
                            Text(Self.line(preview.playlists, L("playlist do Clave vai junto, na pasta Clave"), L("playlists do Clave vão junto, na pasta Clave")))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
            }

            if let message = model.rekordboxMessage {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GroupBox(L("Depois de salvar, no rekordbox")) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1). \(step)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

                }
                .padding(.trailing, 6)
            }

            HStack {
                Spacer()
                Button(L("Fechar")) { model.showRekordboxSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button(L("Salvar o XML…")) { model.chooseWhereToSaveRekordboxXML() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.rekordboxPreview == nil)
            }
        }
        .padding(20)
        .frame(width: 680, height: 600)
    }

    static func line(_ count: Int, _ one: String, _ many: String) -> String {
        count == 1 ? "1 \(one)." : "\(count) \(many)."
    }
}
