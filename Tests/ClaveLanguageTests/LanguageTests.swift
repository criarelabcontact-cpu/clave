import Foundation
import Observation
import Testing
@testable import ClaveLanguage

struct LanguageTests {
    @Test func aPlainTextIsItsOwnKey() {
        let text: LText = "Coleção"
        #expect(text.key == "Coleção")
        #expect(text.arguments.isEmpty)
    }

    @Test func eachValueInTheTextBecomesAPlaceholder() {
        let count = 3, folder = "Sets"
        let text: LText = "\(count) arquivos salvos em \(folder)."
        #expect(text.key == "%@ arquivos salvos em %@.")
        #expect(text.arguments == ["3", "Sets"])
    }

    @Test func portugueseIsTheTextAsWritten() {
        let count = 3
        #expect(Localizer.text("\(count) faixas adicionadas", in: .portuguese) == "3 faixas adicionadas")
        #expect(Localizer.text("Coleção", in: .portuguese) == "Coleção")
    }

    @Test func aTranslationReceivesTheSameValues() {
        let count = 3, folder = "Sets"
        let text: LText = "\(count) arquivos salvos em \(folder)."
        #expect(text.rendered("%@ files saved to %@.") == "3 files saved to Sets.")
    }

    @Test func aTranslationMayChangeTheOrderOfTheValues() {
        let name = "Voz", deck = "A"
        let text: LText = "\(name) do deck \(deck)"
        #expect(text.rendered("Deck %2$@ %1$@") == "Deck A Voz")
        // Dá para repetir um valor e misturar os dois jeitos.
        #expect(text.rendered("%1$@, %1$@ e %2$@") == "Voz, Voz e A")
    }

    @Test func aPercentSignIsJustText() {
        let done = 40
        let text: LText = "Separando os stems… \(done) %"
        #expect(text.key == "Separando os stems… %@ %")
        #expect(text.rendered(text.key) == "Separando os stems… 40 %")
        #expect(text.rendered("Separating stems… %@ %") == "Separating stems… 40 %")
    }

    @Test func aPlaceholderWithoutValueIsLeftAlone() {
        let text: LText = "Coleção"
        #expect(text.rendered("Collection %@ %3$@") == "Collection %@ %3$@")
    }

    @Test func aValueThatLooksLikeAPlaceholderIsNotReadAgain() {
        let title = "%2$@", artist = "Ana"
        let text: LText = "\(title) de \(artist)"
        #expect(text.rendered("%1$@ by %2$@") == "%2$@ by Ana")
    }

    @Test func aTextWithoutTranslationStaysInPortuguese() {
        let text: LText = "Um texto que ninguém traduziu \(7)"
        #expect(Localizer.text(text, in: .english) == "Um texto que ninguém traduziu 7")
        #expect(Localizer.text(text, in: .spanish) == "Um texto que ninguém traduziu 7")
    }

    @Test func theLanguageFollowsTheMacPreferences() {
        #expect(AppLanguage.best(for: ["pt-BR", "en-US"]) == .portuguese)
        #expect(AppLanguage.best(for: ["pt-PT"]) == .portuguese)
        #expect(AppLanguage.best(for: ["es-419", "en"]) == .spanish)
        #expect(AppLanguage.best(for: ["es"]) == .spanish)
        #expect(AppLanguage.best(for: ["en-GB", "pt-BR"]) == .english)
        // O primeiro idioma que o Clave tem, na ordem de preferência da pessoa.
        #expect(AppLanguage.best(for: ["fr-FR", "es-ES", "en"]) == .spanish)
        // Nenhum dos três: inglês.
        #expect(AppLanguage.best(for: ["fr-FR", "de"]) == .english)
        #expect(AppLanguage.best(for: []) == .english)
        // Um código parecido não engana: "est" (estoniano) não é espanhol.
        #expect(AppLanguage.best(for: ["est", "ptx"]) == .english)
    }

    @Test func eachLanguageIsNamedInItsOwnLanguage() {
        #expect(AppLanguage.allCases.map(\.nativeName) == ["Português", "English", "Español"])
        #expect(AppLanguage.allCases.map(\.code) == ["pt", "en", "es"])
    }

    @Test func aNewLocalizerStartsInPortuguese() {
        // Português é o idioma em que os textos estão escritos no código: é o que vale para a linha de
        // comando e para os testes. O app escolhe o idioma da pessoa ao abrir.
        #expect(Localizer().language == .portuguese)
    }

    @Test func whoeverReadTheLanguageIsToldWhenItChanges() {
        let localizer = Localizer()
        final class Flag: @unchecked Sendable { var changed = false }
        let flag = Flag()
        withObservationTracking {
            _ = localizer.text("Coleção")
        } onChange: {
            flag.changed = true
        }
        #expect(!flag.changed)
        localizer.language = .english
        #expect(flag.changed)
        #expect(localizer.language == .english)
    }

    @Test func theSameLanguageAgainTellsNobody() {
        let localizer = Localizer()
        final class Flag: @unchecked Sendable { var changed = false }
        let flag = Flag()
        withObservationTracking {
            _ = localizer.language
        } onChange: {
            flag.changed = true
        }
        localizer.language = .portuguese
        #expect(!flag.changed)
    }

    @Test func theLocaleKeepsTheRegionOfTheMac() {
        #expect(AppLanguage.english.locale(region: "BR").identifier == "en_BR")
        #expect(AppLanguage.spanish.locale(region: "MX").identifier == "es_MX")
        #expect(AppLanguage.portuguese.locale(region: nil).identifier == "pt_BR")
        #expect(AppLanguage.english.locale(region: nil).identifier == "en_US")
        #expect(AppLanguage.spanish.locale(region: nil).identifier == "es_ES")
    }
}
