import Foundation
import Testing
@testable import ClaveLibrary

@Test func removesLeadingTrackNumbers() {
    for dirty in ["01 - Nome", "01. Nome", "1) Nome", "07-Nome", "03_Nome", "(12) Nome", "  5 – Nome", "001 - Nome"] {
        #expect(TagCleaner.cleanTitle(dirty) == "Nome", "\(dirty)")
    }
}

@Test func keepsNumbersThatBelongToTheTitle() {
    for title in ["99 Problems", "1979", "24-7 Love", "50 Cent - In da Club", "6A - Energy 6 - Nome", "100% Pure", "7 Seconds", "3.14 Ways"] {
        #expect(TagCleaner.cleanTitle(title) == title, "\(title)")
    }
}

@Test func removesSites() {
    #expect(TagCleaner.cleanText("Nome [www.site.com]") == "Nome")
    #expect(TagCleaner.cleanText("Nome (site.com.br)") == "Nome")
    #expect(TagCleaner.cleanText("Nome - www.site.com.br") == "Nome")
    #expect(TagCleaner.cleanText("Downloaded from site.net") == "")
    #expect(TagCleaner.cleanText("Baixado de www.musicas.com.br - Remix") == "Remix")
    #expect(TagCleaner.cleanText("https://site.com/x?y=1") == "")
    #expect(TagCleaner.cleanText("Bom para abrir | promodj.ru") == "Bom para abrir")
    #expect(TagCleaner.cleanText("WWW.SITE.COM Nome") == "Nome")
    #expect(TagCleaner.cleanText("Artista @ primemusic.ru") == "Artista")
    #expect(TagCleaner.cleanTitle("01 - Nome (www.baixar.net)") == "Nome")
    #expect(TagCleaner.cleanText("www.so-o-site.io") == "")
}

@Test func keepsNamesWithDots() {
    for name in ["will.i.am", "Mr. Probz", "R.I.O.", "Vol. 2", "M.I.A.", "A.M.E.", "Give.It.To.Me", "Feat. Fulano", "St. Germain", "6A - Energy 6 - meu comentário", "No. 1", "Welcome.To.The.Club"] {
        #expect(TagCleaner.cleanText(name) == name, "\(name)")
    }
}

@Test func tidiesSpacesAndEmptyBrackets() {
    #expect(TagCleaner.cleanText("  Nome   da    faixa ") == "Nome da faixa")
    #expect(TagCleaner.cleanText("Nome () [ ]") == "Nome")
    #expect(TagCleaner.cleanText("Nome (Original Mix)") == "Nome (Original Mix)")
    #expect(TagCleaner.cleanText("") == "")
}

@Test func underscoresBecomeSpaces() {
    #expect(TagCleaner.cleanTitle("Nome_da_Musica") == "Nome da Musica")
    #expect(TagCleaner.cleanTitle("03_Nome_da_Musica") == "Nome da Musica")
    #expect(TagCleaner.cleanTitle("Nome da_Musica") == "Nome da_Musica")
}

@Test func proposalsOnlyForChangedFields() throws {
    let store = try makeStore()
    let dirty = try addTrack(store, "01 - Sujo [www.site.com]", artist: "Artista", comment: "Baixado de site.com.br")
    let clean = try addTrack(store, "Limpo", artist: "will.i.am", comment: "6A - Energy 6")
    let onlySite = try addTrack(store, "www.site.com")
    let proposals = TagCleaner.proposals(for: [dirty, clean, onlySite])
    #expect(proposals == [
        CleanupProposal(trackID: dirty.id, field: .title, before: "01 - Sujo [www.site.com]", after: "Sujo"),
        CleanupProposal(trackID: dirty.id, field: .comment, before: "Baixado de site.com.br", after: ""),
    ])
    #expect(Set(proposals.map(\.id)).count == 2)
}


@Test func numbersGluedToANameStay() {
    for title in ["8-Bit Heart", "2-Step Anthem", "3.A.M. Eternal", "7-Eleven", "1.Outro"] {
        #expect(TagCleaner.cleanTitle(title) == title, "\(title)")
    }
}

@Test func cleaningNeverEmptiesArtistOrAlbum() throws {
    let store = try makeStore()
    let track = try addTrack(store, "Faixa", artist: "Sub.Org")
    #expect(TagCleaner.proposals(for: [track]).isEmpty)
}
