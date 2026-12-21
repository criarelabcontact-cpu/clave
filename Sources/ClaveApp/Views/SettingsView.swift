import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// Ajustes: como o tom é escrito, o que é gravado nos arquivos, a capa e a aparência da janela.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker(L("Idioma"), selection: Binding(get: { Localizer.shared.language }, set: { LanguageChoice.choose($0) })) {
                    // Cada idioma com o nome escrito nele mesmo, para ser achado com o app em qualquer idioma.
                    ForEach(AppLanguage.allCases) { Text($0.nativeName).tag($0) }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Label(L("Idioma"), systemImage: "globe")
            } footer: {
                Text(L("O Clave muda de idioma na hora. Os menus do macOS, no alto da tela, mudam na próxima vez que o Clave abrir."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(L("Como mostrar o tom"), selection: $model.keyDisplay) {
                    Text(L("Código (8A)")).tag(KeyDisplay.code)
                    Text(L("Nome musical (Am)")).tag(KeyDisplay.name)
                    Text(L("Os dois (8A · Am)")).tag(KeyDisplay.both)
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text(L("Tom"))
            } footer: {
                Text(L("O código põe os tons numa roda: números vizinhos combinam, e A (menor) combina com B (maior) da mesma casa. A escolha vale para a tela e para o que é gravado nos arquivos."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(L("O que escrever"), selection: $model.writeSettings.content) {
                    ForEach(WriteContent.allCases, id: \.self) { Text(WriteWording.title($0)).tag($0) }
                }
                Picker(L("Onde"), selection: $model.writeSettings.position) {
                    ForEach(WritePosition.allCases, id: \.self) { Text(WriteWording.title($0)).tag($0) }
                }
                LabeledContent(L("Exemplo"), value: WriteWording.example(model.writeSettings, display: model.keyDisplay))
                Toggle(L("Gravar também o campo de tom"), isOn: $model.writeSettings.writeKeyField)
                Toggle(L("Gravar também o campo de BPM"), isOn: $model.writeSettings.writeBpmField)
                Picker(L("Energia num campo à parte"), selection: $model.writeSettings.energyField) {
                    ForEach(EnergyField.allCases, id: \.self) { Text(WriteWording.title($0)).tag($0) }
                }
                Toggle(L("Zero à esquerda no código (05A em vez de 5A)"), isOn: $model.writeSettings.leadingZero)
            } header: {
                Text(L("Gravar nos arquivos"))
            } footer: {
                Text(L("Nada é gravado sozinho: o Clave só escreve num arquivo quando você usa Gravar. Os campos de tom e de BPM são os que o rekordbox e os outros programas de DJ leem. Se você mudar estes ajustes, as faixas voltam para a lista A gravar nos arquivos."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(L("Capa"), selection: $model.writeSettings.coverStyle) {
                    ForEach(CoverStyle.allCases, id: \.self) { Text(WriteWording.title($0)).tag($0) }
                }
                CoverPreviewView(
                    style: model.writeSettings.coverStyle, display: model.keyDisplay,
                    leadingZero: model.writeSettings.leadingZero, original: model.previewArtwork)
            } header: {
                Text(L("Capa com o tom"))
            } footer: {
                Text(L("Serve para ler o tom na tela do player. A capa original fica guardada dentro do arquivo e volta quando você escolher Manter a capa original e gravar de novo."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Serato", isOn: $model.exportSettings.seratoEnabled)
                Toggle("Traktor", isOn: $model.exportSettings.traktorEnabled)
            } header: {
                Text(L("Serato e Traktor (não conferidos no programa real)"))
            } footer: {
                Text(L("Estes dois não puderam ser conferidos nos programas de verdade, porque não estão instalados neste Mac. Ligados, aparecem no menu Arquivo. Serato: grava os cues dentro dos arquivos MP3 e AIFF e cria crates com as playlists; música que o Serato já analisou fica de fora, porque ele guarda marcações próprias que o Clave não troca. Traktor: acrescenta cues e playlists ao collection.nml que você escolher, depois de fazer uma cópia de segurança. Nenhum dos dois troca cues que já existem. Para o rekordbox, use Arquivo → Exportar para o rekordbox."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(L("Separar os stems ao carregar uma faixa no deck"), isOn: $model.stemsAutomatic)
                    .disabled(!model.hasStems)
            } header: {
                Text(L("Stems"))
            } footer: {
                Text(model.hasStems
                    ? L("Cada faixa que entra num deck é separada em voz, melodia, baixo e bateria. Leva cerca de meio minuto por faixa e usa bastante memória enquanto trabalha. Desligado, a separação só acontece quando você pedir no menu Stems do deck. Os stems ficam numa pasta temporária e somem quando o Clave fecha.")
                    : L("O separador de stems não está instalado neste app."))
                    .foregroundStyle(.secondary)
            }

            Section(L("Aparência")) {
                Picker(L("Janela"), selection: $model.appearance) {
                    Text(L("Igual ao sistema")).tag(Appearance.system)
                    Text(L("Clara")).tag(Appearance.light)
                    Text(L("Escura")).tag(Appearance.dark)
                }
                .pickerStyle(.radioGroup)
            }

            Section(L("Coleção")) {
                LabeledContent(L("Faixas"), value: "\(model.counts.all)")
                LabeledContent(L("Onde fica guardada"), value: Startup.databaseURL().path)
                Text(L("Toda gravação é feita numa cópia; o áudio é conferido e só então o arquivo é trocado."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(Color.brandAccent)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.brandBackground)
    }
}
