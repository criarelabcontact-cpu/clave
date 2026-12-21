import Foundation

/// As traduções, procuradas pelo texto em português. Cada idioma tem a sua lista num arquivo próprio
/// (`Strings.en.swift`, `Strings.es.swift`): acrescentar um idioma é acrescentar uma lista.
enum Translations {
    static let english = table(Strings.english)
    static let spanish = table(Strings.spanish)

    /// Uma chave repetida na lista não derruba o app: vale a primeira. Um teste acusa a repetição.
    static func table(_ pairs: [(String, String)]) -> [String: String] {
        Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    static func pairs(for language: AppLanguage) -> [(String, String)] {
        switch language {
        case .portuguese: return []
        case .english: return Strings.english
        case .spanish: return Strings.spanish
        }
    }

    static func template(for key: String, in language: AppLanguage) -> String? {
        switch language {
        case .portuguese: return nil
        case .english: return english[key]
        case .spanish: return spanish[key]
        }
    }
}

/// As listas de cada idioma: (texto em português, tradução).
enum Strings {}
