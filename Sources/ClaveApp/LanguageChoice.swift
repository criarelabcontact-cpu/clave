import ClaveLanguage
import SwiftUI

/// A escolha de idioma do app. Ao abrir, vale o idioma do Mac (ou o que a pessoa escolheu para o Clave);
/// quando ela escolhe outro nos Ajustes, ele vale na hora e fica guardado.
///
/// A escolha é guardada no mesmo lugar em que o macOS guarda o idioma de cada app (Ajustes do Sistema >
/// Geral > Idioma e Região > Aplicativos): as duas telas mostram sempre a mesma escolha, e os menus do
/// sistema (Editar, Janela) seguem junto na abertura seguinte.
enum LanguageChoice {
    static let key = "AppleLanguages"

    static func start(localizer: Localizer = .shared, preferences: [String] = Locale.preferredLanguages) {
        localizer.language = AppLanguage.best(for: preferences)
    }

    static func choose(
        _ language: AppLanguage, localizer: Localizer = .shared,
        save: ([String]) -> Void = { UserDefaults.standard.set($0, forKey: LanguageChoice.key) }
    ) {
        localizer.language = language
        save(preference(for: language))
    }

    /// Como o macOS escreve cada idioma na lista de preferências.
    static func preference(for language: AppLanguage) -> [String] {
        switch language {
        case .portuguese: return ["pt-BR"]
        case .english: return ["en"]
        case .spanish: return ["es"]
        }
    }
}

/// Refaz a janela inteira quando o idioma muda, para não sobrar nenhum texto no idioma antigo (títulos de
/// colunas e de menus que o sistema guarda), e passa o idioma para as datas e os números.
struct LanguageScope<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let language = Localizer.shared.language
        content
            .id(language)
            .environment(\.locale, language.locale)
    }
}
