import Foundation

/// Os idiomas em que o Clave fala com a pessoa.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case portuguese = "pt"
    case english = "en"
    case spanish = "es"

    public var id: String { rawValue }

    /// O código do idioma, como o macOS escreve ("pt", "en", "es").
    public var code: String { rawValue }

    /// O nome do idioma escrito nele mesmo, para a pessoa achar o seu mesmo com o app em outro idioma.
    public var nativeName: String {
        switch self {
        case .portuguese: return "Português"
        case .english: return "English"
        case .spanish: return "Español"
        }
    }

    /// O idioma para uma lista de preferências do Mac (como "pt-BR", "es-419", "en"), na ordem da pessoa:
    /// vale o primeiro que o Clave tem. Sem nenhum dos três, inglês.
    public static func best(for preferences: [String]) -> AppLanguage {
        for preference in preferences {
            let code = preference.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() }
            if let language = code.flatMap(AppLanguage.init(rawValue:)) { return language }
        }
        return .english
    }

    /// Datas e números no idioma escolhido, com os costumes da região do Mac (dia antes do mês, por exemplo).
    public var locale: Locale { locale(region: Locale.current.region?.identifier) }

    func locale(region: String?) -> Locale {
        let fallback: String
        switch self {
        case .portuguese: fallback = "BR"
        case .english: fallback = "US"
        case .spanish: fallback = "ES"
        }
        return Locale(identifier: "\(code)_\(region ?? fallback)")
    }
}
