import ClaveLanguage
import Foundation
import Testing
@testable import ClaveApp

struct LanguageChoiceTests {
    @Test func theAppOpensInTheLanguageOfTheMac() {
        let localizer = Localizer()
        LanguageChoice.start(localizer: localizer, preferences: ["es-MX", "en-US"])
        #expect(localizer.language == .spanish)
        LanguageChoice.start(localizer: localizer, preferences: ["de-DE"])
        #expect(localizer.language == .english)
        LanguageChoice.start(localizer: localizer, preferences: ["pt-BR"])
        #expect(localizer.language == .portuguese)
    }

    @Test func aChosenLanguageIsUsedAtOnceAndKeptForTheNextTime() {
        let localizer = Localizer()
        var saved: [String] = []
        LanguageChoice.choose(.spanish, localizer: localizer) { saved = $0 }
        #expect(localizer.language == .spanish)
        #expect(saved == ["es"])
        // Na próxima abertura, as preferências do app já trazem a escolha.
        let next = Localizer()
        LanguageChoice.start(localizer: next, preferences: saved)
        #expect(next.language == .spanish)
    }

    @Test func everyChoiceComesBackTheSameOnTheNextOpening() {
        for language in AppLanguage.allCases {
            #expect(AppLanguage.best(for: LanguageChoice.preference(for: language)) == language)
        }
        // O macOS escreve o português do Brasil assim; "pt" sozinho ele também lê como o do Brasil.
        #expect(LanguageChoice.preference(for: .portuguese) == ["pt-BR"])
    }
}
