import Foundation
import Testing
@testable import ClaveLanguage

/// Confere o código inteiro: todo texto que a pessoa lê passa por `L(...)` e tem tradução nos dois
/// outros idiomas. Quem acrescentar um texto novo sem tradução faz estes testes falharem.
struct CatalogueTests {
    /// As pastas do app. A linha de comando (`clave-cli`) fica de fora: ela só fala português.
    static let appFolders = ["ClaveApp"]
    static let libraryFolders = ["ClaveEngine", "ClaveTags", "ClaveStems", "ClaveLibrary"]

    static func describe(_ literal: ScannedLiteral) -> String {
        "\(literal.file):\(literal.line)  \"\(literal.key.replacingOccurrences(of: "\n", with: "\\n"))\""
    }

    static func hasLetter(_ text: String) -> Bool {
        text.contains(where: \.isLetter)
    }

    /// Nome de símbolo do sistema (`star.fill`, `arrow.left.arrow.right`): tem sempre um ponto.
    static func looksLikeSymbol(_ text: String) -> Bool {
        text.range(of: #"^[a-z0-9]+(\.[a-z0-9]+)+$"#, options: .regularExpression) != nil
    }

    static func usedKeys() throws -> [String: ScannedLiteral] {
        var keys: [String: ScannedLiteral] = [:]
        for source in try SourceScan.sources(in: appFolders + libraryFolders) {
            for literal in source.literals where literal.wrapped && keys[literal.key] == nil {
                keys[literal.key] = literal
            }
        }
        return keys
    }

    @Test func everyTextOfTheAppGoesThroughTheTranslation() throws {
        let loose = try SourceScan.sources(in: Self.appFolders).flatMap(\.literals).filter { literal in
            !literal.wrapped && !literal.raw && Self.hasLetter(literal.plain) && !Self.looksLikeSymbol(literal.key)
                && !Allowed.app.contains(literal.key)
        }
        #expect(loose.isEmpty, "Textos do app fora de L(...):\n\(loose.map(Self.describe).joined(separator: "\n"))")
    }

    /// Nas bibliotecas quase tudo entre aspas é técnico (SQL, nomes de tags). Aqui a regra é mais frouxa:
    /// o que tem cara de frase em português (acento, ou duas palavras minúsculas seguidas) passa por `L(...)`.
    @Test func everySentenceOfTheLibrariesGoesThroughTheTranslation() throws {
        let loose = try SourceScan.sources(in: Self.libraryFolders).flatMap(\.literals).filter(Self.looksLikeLooseSentence)
        #expect(loose.isEmpty, "Frases das bibliotecas fora de L(...):\n\(loose.map(Self.describe).joined(separator: "\n"))")
    }

    static func looksLikeLooseSentence(_ literal: ScannedLiteral) -> Bool {
        guard !literal.wrapped, !literal.raw, !Allowed.libraries.contains(literal.key) else { return false }
        // Comandos do banco de dados e pedaços de XML não são frases.
        let technical = #"\b(SELECT|INSERT|UPDATE|DELETE|CREATE|JOIN|WHERE|PRAGMA)\b|<\?xml|</"#
        guard literal.plain.range(of: technical, options: .regularExpression) == nil else { return false }
        let words = literal.plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let accent = words.range(of: "[À-ÿ]", options: .regularExpression) != nil
        let sentence = words.range(of: "[a-zà-ÿ]{2,} [a-zà-ÿ]{2,}", options: .regularExpression) != nil
        return accent || sentence
    }

    @Test func noTranslatedTextSpansSeveralLines() throws {
        let long = try SourceScan.sources(in: Self.appFolders + Self.libraryFolders).flatMap(\.literals)
            .filter { $0.wrapped && $0.multiline }
        #expect(long.isEmpty, "Use \\n num texto de uma linha só:\n\(long.map(Self.describe).joined(separator: "\n"))")
    }

    @Test func everyTextHasEnglishAndSpanish() throws {
        let used = try Self.usedKeys()
        for language in [AppLanguage.english, .spanish] {
            let missing = used.filter { Translations.template(for: $0.key, in: language) == nil }
                .values.sorted { ($0.file, $0.line) < ($1.file, $1.line) }
            #expect(missing.isEmpty, "Sem tradução para \(language.nativeName):\n\(missing.map(Self.describe).joined(separator: "\n"))")
        }
    }

    @Test func noTranslationIsLeftOver() throws {
        let used = try Self.usedKeys()
        for language in [AppLanguage.english, .spanish] {
            let extra = Translations.pairs(for: language).map(\.0).filter { used[$0] == nil }
            #expect(extra.isEmpty, "Traduções de \(language.nativeName) que nenhum texto usa:\n\(extra.joined(separator: "\n"))")
        }
    }

    @Test func noTextIsTranslatedTwice() {
        for language in [AppLanguage.english, .spanish] {
            var seen: Set<String> = [], twice: [String] = []
            for (key, _) in Translations.pairs(for: language) where !seen.insert(key).inserted {
                twice.append(key)
            }
            #expect(twice.isEmpty, "Repetidos em \(language.nativeName):\n\(twice.joined(separator: "\n"))")
        }
    }

    /// Os valores que uma tradução usa: [1, 2] para "%@ ... %@" e para "%2$@ ... %1$@".
    static func placeholders(_ template: String) -> (positions: [Int], mixed: Bool) {
        var positions: [Int] = [], next = 1, sequential = false, positional = false
        var rest = Substring(template)
        while let percent = rest.firstIndex(of: "%") {
            let after = rest[rest.index(after: percent)...]
            let digits = after.prefix(while: \.isWholeNumber)
            if after.first == "@" {
                positions.append(next)
                next += 1
                sequential = true
                rest = after.dropFirst()
            } else if !digits.isEmpty, after.dropFirst(digits.count).hasPrefix("$@"), let position = Int(digits) {
                positions.append(position)
                positional = true
                rest = after.dropFirst(digits.count + 2)
            } else {
                rest = after
            }
        }
        return (positions, sequential && positional)
    }

    @Test func thePlaceholderReaderKnowsBothWritings() {
        #expect(Self.placeholders("%@ de %@").positions == [1, 2])
        #expect(Self.placeholders("%2$@ of %1$@").positions == [2, 1])
        #expect(Self.placeholders("50 % de %@").positions == [1])
        #expect(Self.placeholders("%1$@ e %@").mixed)
        #expect(!Self.placeholders("%@ e %@").mixed)
    }

    @Test func everyTranslationKeepsTheValuesOfTheText() {
        for language in [AppLanguage.english, .spanish] {
            var wrong: [String] = []
            for (key, translation) in Translations.pairs(for: language) {
                let expected = Set(Self.placeholders(key).positions)
                let found = Self.placeholders(translation)
                if found.mixed || Set(found.positions) != expected {
                    wrong.append("\"\(key)\" → \"\(translation)\"")
                }
                if translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !key.isEmpty {
                    wrong.append("\"\(key)\" → vazio")
                }
            }
            #expect(wrong.isEmpty, "Valores trocados em \(language.nativeName):\n\(wrong.joined(separator: "\n"))")
        }
    }

    /// Um texto traduzido no valor inicial de uma propriedade guardada (`static let titulo = L("...")`)
    /// é calculado uma vez só e fica no idioma em que o app abriu. Tem de ser uma propriedade calculada.
    @Test func noTextIsFrozenInTheLanguageTheAppOpenedIn() throws {
        var frozen: [String] = []
        for source in try SourceScan.sources(in: Self.appFolders + Self.libraryFolders) {
            let wrapped = source.literals.filter(\.wrapped)
            for initializer in source.storedPropertyInitializers() {
                for literal in wrapped where initializer.range.contains(literal.start) {
                    frozen.append(Self.describe(literal))
                }
            }
        }
        #expect(frozen.isEmpty, "Textos calculados uma vez só:\n\(frozen.joined(separator: "\n"))")
    }

    @Test func theScannerReadsTextsValuesAndComments() {
        let code = """
        // um "comentário" não conta
        let a = L("Olá, \\(nome)! Você tem \\(n) faixas.")
        let b = "solto \\(x ? "dentro" : L("traduzido")) fim"
        let c = #"cru \\d+"#
        let d = L("aspas \\"assim\\" e \\u{201C}curvas\\u{201D}")
        static let e = [L("parado")]
        var f: String { L("vivo") }
        """
        let source = SourceScan.scan(code, file: "x.swift")
        let keys = source.literals.map(\.key)
        #expect(!keys.contains(where: { $0.contains("comentário") }))
        #expect(keys.contains("Olá, %@! Você tem %@ faixas."))
        #expect(source.literals.first { $0.key == "Olá, %@! Você tem %@ faixas." }?.wrapped == true)
        let loose = source.literals.first { $0.key == "solto %@ fim" }
        #expect(loose?.wrapped == false && loose?.plain == "solto  fim")
        #expect(source.literals.first { $0.key == "dentro" }.map { $0.nested && !$0.wrapped } == true)
        #expect(source.literals.first { $0.key == "traduzido" }.map { $0.nested && $0.wrapped } == true)
        #expect(source.literals.first { $0.raw }?.key == "cru \\d+")
        #expect(keys.contains("aspas \"assim\" e \u{201C}curvas\u{201D}"))
        let frozen = source.storedPropertyInitializers().flatMap { initializer in
            source.literals.filter { $0.wrapped && initializer.range.contains($0.start) }.map(\.key)
        }
        // Dentro de um tipo, `let a` e `let d` também seriam propriedades guardadas; no arquivo solto, idem.
        #expect(frozen.contains("parado"))
        #expect(!frozen.contains("vivo"))
    }
}
