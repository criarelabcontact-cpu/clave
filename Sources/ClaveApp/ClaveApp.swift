import ClaveLanguage
import AppKit
import ClaveLibrary
import SwiftUI

@main
struct ClaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var startup = Startup()

    init() {
        // A cor de seleção do app (linha escolhida na tabela e na barra lateral, botão padrão das janelas)
        // passa a ser o laranja do sistema, o vizinho mais próximo do âmbar da marca com que o macOS ainda
        // garante leitura do texto branco. É só um padrão do app: se a pessoa escolheu uma cor de destaque
        // nos Ajustes do Mac, vale a escolha dela.
        UserDefaults.standard.register(defaults: ["AppleAccentColor": 1])
        // O idioma do Mac, ou o que a pessoa escolheu para o Clave: português, inglês ou espanhol.
        LanguageChoice.start()
    }

    var body: some Scene {
        Window("Clave", id: "main") {
            Group {
                if let model = startup.model {
                    // Toda vez que o app abre, o logo aparece por uns segundos antes.
                    LaunchContainer {
                        LanguageScope { RootView() }
                            .environment(model)
                            .onAppear { delegate.attach(model) }
                    }
                } else {
                    StartupErrorView(message: startup.errorMessage)
                }
            }
            .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1_280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("Adicionar músicas…")) { startup.model?.chooseFilesToAdd() }
                    .keyboardShortcut("o")
                Divider()
                Button(L("Nova playlist…")) { startup.model?.playlistDraft = PlaylistDraft() }
                    .keyboardShortcut("n")
                Button(L("Nova pasta…")) { startup.model?.playlistDraft = PlaylistDraft(isFolder: true) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button(L("Exportar para o rekordbox…")) { startup.model?.openRekordboxSheet() }
                    .keyboardShortcut("e")
                if let model = startup.model {
                    OtherDJMenu(model: model)
                }
            }
            CommandMenu(L("Faixa")) {
                Button(L("Carregar no player")) {
                    guard let model = startup.model,
                          let id = model.tracks.first(where: { model.selection.contains($0.id) })?.id else { return }
                    model.load(trackID: id)
                }
                .keyboardShortcut(.return, modifiers: [.command])
                Button(L("Dados da música")) {
                    guard let model = startup.model else { return }
                    model.tab = .collection
                    model.showInfoPanel.toggle()
                }
                .keyboardShortcut("i")
                Button(L("Analisar de novo")) {
                    guard let model = startup.model, !model.selection.isEmpty else { return }
                    model.reanalyze(model.selection)
                }
                .keyboardShortcut("r")
                Button(L("Mostrar no Finder")) {
                    guard let model = startup.model else { return }
                    model.revealInFinder(model.selection)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                Button(L("Exportar acordes em MIDI…")) {
                    guard let model = startup.model,
                          let id = model.tracks.first(where: { model.selection.contains($0.id) })?.id else { return }
                    model.chooseWhereToSaveMIDI(id)
                }
                Divider()
                Button(L("Gravar nos arquivos…")) {
                    guard let model = startup.model else { return }
                    afterEndingEdits { model.requestWrite(model.selection) }
                }
                .keyboardShortcut("s")
                Button(L("Gravar tudo o que falta…")) {
                    guard let model = startup.model else { return }
                    afterEndingEdits { model.requestWriteAllPending() }
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                Button(L("Limpar tags…")) {
                    guard let model = startup.model else { return }
                    afterEndingEdits { model.proposeCleanup(model.selection) }
                }
                Divider()
                if let model = startup.model {
                    AddToPlaylistMenu(model: model)
                }
                Divider()
                Button(L("Remover da coleção…")) {
                    guard let model = startup.model else { return }
                    model.pendingRemoval = model.selection
                }
                .keyboardShortcut(.delete)
            }
            CommandMenu(L("Decks")) {
                Button(L("Abrir a aba Decks")) { startup.model?.tab = .decks }
                    .keyboardShortcut("2")
                Button(L("Voltar para a Coleção")) { startup.model?.tab = .collection }
                    .keyboardShortcut("1")
                Divider()
                Button(L("Carregar a faixa selecionada no deck A")) {
                    guard let model = startup.model,
                          let id = model.tracks.first(where: { model.selection.contains($0.id) })?.id else { return }
                    model.tab = .decks
                    model.decks.loadAnchor(trackID: id)
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                Button(L("Testar ou parar")) {
                    guard let model = startup.model else { return }
                    model.tab = .decks
                    model.decks.toggleTest()
                }
                .keyboardShortcut("t")
                Button(L("Próxima ideia")) { startup.model?.decks.nextIdea() }
                    .keyboardShortcut("]")
                Button(L("Ideia anterior")) { startup.model?.decks.previousIdea() }
                    .keyboardShortcut("[")
                Divider()
                Button(L("Modo Mashup")) { startup.model?.decks.mode = .mashup }
                Button(L("Modo DJ Mix")) { startup.model?.decks.mode = .djMix }
                Divider()
                Button(L("Salvar mashup")) { startup.model?.decks.saveMashup() }
                    .keyboardShortcut("d")
                Button(L("Salvar na playlist…")) {
                    guard let model = startup.model, model.decks.state(.a).track != nil, model.decks.state(.b).track != nil else { return }
                    model.showSaveToPlaylist = true
                }
                Button(L("Mover o deck B para o deck A")) { startup.model?.decks.moveBToA() }
                Divider()
                Menu(L("Stems do deck A")) { StemMenuItems(model: startup.model, deck: .a) }
                Menu(L("Stems do deck B")) { StemMenuItems(model: startup.model, deck: .b) }
                Divider()
                Button(L("Ver os mashups favoritos")) { startup.model?.sidebarSelection = .mashups }
            }
            CommandMenu(L("Tocar")) {
                Button(L("Tocar ou pausar")) {
                    guard let model = startup.model else { return }
                    if model.tab == .decks {
                        model.decks.toggleTest()
                    } else {
                        model.player.toggle()
                    }
                }
                .keyboardShortcut("p")
                Button(L("Faixa anterior")) { startup.model?.loadPreviousTrack() }
                    .keyboardShortcut(.upArrow, modifiers: [.command])
                Button(L("Próxima faixa")) { startup.model?.loadNextTrack() }
                    .keyboardShortcut(.downArrow, modifiers: [.command])
                Divider()
                Button(L("Cue anterior")) { startup.model?.jumpToPreviousCue() }
                    .keyboardShortcut(.leftArrow, modifiers: [.command])
                Button(L("Próximo cue")) { startup.model?.jumpToNextCue() }
                    .keyboardShortcut(.rightArrow, modifiers: [.command])
                Button(L("Marcar cue aqui")) { startup.model?.addCueAtPlayhead() }
                    .keyboardShortcut("k")
                Button(L("Snap cue")) { startup.model?.snapSelectedCueToPlayhead() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button(L("Apagar o cue selecionado")) {
                    guard let model = startup.model, let id = model.selectedCueID else { return }
                    model.deleteCue(id: id)
                }
            }
        }
    }
}

/// Os itens de Serato e Traktor do menu Arquivo. Só aparecem quando o dono liga cada um nos Ajustes.
struct OtherDJMenu: View {
    let model: AppModel

    var body: some View {
        if model.exportSettings.seratoEnabled {
            Button(L("Gravar cues para o Serato…")) { model.requestSeratoCues() }
            Button(L("Criar crates do Serato…")) { model.chooseSeratoFolder() }
        }
        if model.exportSettings.traktorEnabled {
            Button(L("Levar cues e playlists para o Traktor…")) { model.chooseTraktorCollection() }
        }
    }
}

/// Submenu "Adicionar à playlist" da barra de menus, com as playlists que existem agora.
struct AddToPlaylistMenu: View {
    let model: AppModel

    var body: some View {
        Menu(L("Adicionar à playlist")) {
            if model.flatPlaylists.isEmpty {
                Text(L("Nenhuma playlist ainda"))
            }
            ForEach(model.flatPlaylists, id: \.id) { playlist in
                Button(playlist.title) {
                    let ids = model.tracks.filter { model.selection.contains($0.id) }.map(\.id)
                    guard !ids.isEmpty else { return }
                    model.addToPlaylist(ids, playlistID: playlist.id)
                }
            }
        }
        if model.isShowingPlaylist {
            Button(L("Tirar desta playlist")) { model.removeFromCurrentPlaylist(model.selection) }
        }
    }
}

/// Abre o banco uma única vez, quando o app começa.
@MainActor
final class Startup {
    let model: AppModel?
    let errorMessage: String

    init() {
        do {
            model = try AppModel(databaseURL: Self.databaseURL())
            errorMessage = ""
        } catch {
            model = nil
            errorMessage = L("Não consegui abrir a coleção em \(Self.databaseURL().path).\n\(error.localizedDescription)")
        }
    }

    /// `CLAVE_DB` no ambiente escolhe outro arquivo de banco, para testes.
    static func databaseURL() -> URL {
        if let custom = ProcessInfo.processInfo.environment["CLAVE_DB"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Clave").appendingPathComponent("clave.sqlite")
    }
}

/// Recebe os arquivos soltos no ícone do app ou abertos com "Abrir com".
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var waiting: [URL] = []

    @MainActor
    func attach(_ model: AppModel) {
        self.model = model
        model.startBackgroundChores()
        guard !waiting.isEmpty else { return }
        let urls = waiting
        waiting = []
        Task { await model.importURLs(urls) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let model else {
            waiting += urls
            return
        }
        Task { @MainActor in await model.importURLs(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Ao sair, a faixa sai do player: se for um OGG, o WAV temporário dele é apagado.
    func applicationWillTerminate(_ notification: Notification) {
        model?.player.unload()
        model?.discardMashupTemporaries()
        model?.shutDownStems()
    }

    /// Fechar o app no meio de uma gravação espera a faixa em curso terminar.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.finishWritingBeforeQuit({ NSApp.reply(toApplicationShouldTerminate: true) }) else {
            return .terminateNow
        }
        return .terminateLater
    }
}

struct StartupErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 36))
                .foregroundStyle(.orange)
            Text(L("O Clave não conseguiu começar"))
                .font(.title2.weight(.semibold))
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(40)
    }
}
