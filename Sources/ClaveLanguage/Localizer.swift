import Foundation
import Observation

/// Guarda o idioma em uso e entrega cada texto nele. As telas que pedem um texto são avisadas quando o
/// idioma muda, e se refazem sozinhas.
///
/// Começa em português, o idioma em que os textos estão escritos no código: é o que vale para a linha de
/// comando e para os testes. O app escolhe o idioma da pessoa ao abrir.
public final class Localizer: Observable, @unchecked Sendable {
    public static let shared = Localizer()

    private let registrar = ObservationRegistrar()
    private let lock = NSLock()
    private var stored: AppLanguage

    public init(language: AppLanguage = .portuguese) {
        stored = language
    }

    /// Pode ser lido de qualquer fila: as mensagens de erro nascem fora da fila principal.
    public var language: AppLanguage {
        get {
            registrar.access(self, keyPath: \.language)
            return lock.withLock { stored }
        }
        set {
            guard lock.withLock({ stored != newValue }) else { return }
            registrar.withMutation(of: self, keyPath: \.language) {
                lock.withLock { stored = newValue }
            }
        }
    }

    public func text(_ text: LText) -> String {
        Self.text(text, in: language)
    }

    /// O texto num idioma. Sem tradução, sai em português: melhor que uma tela com um buraco.
    public static func text(_ text: LText, in language: AppLanguage) -> String {
        text.rendered(Translations.template(for: text.key, in: language) ?? text.key)
    }
}

/// O texto no idioma em uso. Todo texto que a pessoa lê passa por aqui: `Text(L("Coleção"))`,
/// `L("\(n) faixas adicionadas")`.
public func L(_ text: LText) -> String {
    Localizer.shared.text(text)
}
