import Foundation
import Testing
@testable import ClaveLibrary

/// Um XML como o que o rekordbox exporta, com três faixas.
let rekordboxSample = """
<?xml version="1.0" encoding="UTF-8"?>
<DJ_PLAYLISTS Version="1.0.0">
  <PRODUCT Name="rekordbox" Version="7.0.5" Company="AlphaTheta"/>
  <COLLECTION Entries="3">
    <TRACK TrackID="11" Name="Com cues" Artist="Artista" Album="" Genre="House" Kind="MP3 File" Size="100" TotalTime="200" AverageBpm="124.00" Rating="0" Location="file://localhost/Users/dj/Music/Com%20cues.mp3" Tonality="8A" MeuAtributo="fica">
      <TEMPO Inizio="0.100" Bpm="124.00" Metro="4/4" Battito="1"/>
      <POSITION_MARK Name="" Type="0" Start="0.100" Num="-1"/>
      <POSITION_MARK Name="A" Type="0" Start="30.000" Num="0" Red="40" Green="226" Blue="20"/>
      <POSITION_MARK Name="volta" Type="4" Start="60.000" End="64.000" Num="1"/>
    </TRACK>
    <TRACK TrackID="12" Name="Sem cues" Artist="Ação &amp; Cia" Kind="WAV File" TotalTime="100" AverageBpm="128.00" Location="file://localhost/Users/dj/Music/A%C3%A7%C3%A3o%20%26%20Cia%20%231.wav">
      <TEMPO Inizio="0.050" Bpm="120.00" Metro="4/4" Battito="1"/>
      <TEMPO Inizio="60.050" Bpm="150.00" Metro="4/4" Battito="1"/>
    </TRACK>
    <TRACK TrackID="13" Name="Sem lugar" Artist=""/>
  </COLLECTION>
  <PLAYLISTS><NODE Type="0" Name="ROOT" Count="0"/></PLAYLISTS>
</DJ_PLAYLISTS>
"""

@Test func readsTracksTemposAndMarks() throws {
    let library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
    #expect(library.tracks.count == 3)
    let first = library.tracks[0]
    #expect(first.trackID == "11")
    #expect(first.path == "/Users/dj/Music/Com cues.mp3")
    #expect(first.tempos.map(\.inizio) == [0.1])
    #expect(first.tempos.map(\.bpm) == [124])
    #expect(first.marks.map(\.num) == [-1, 0, 1])
    #expect(first.marks.map(\.type) == [0, 0, 4])
    #expect(library.tracks[1].tempos.map(\.bpm) == [120, 150])
    #expect(library.tracks[1].marks.isEmpty)
}

@Test func decodesLocationWithSpacesAccentsAndSymbols() throws {
    let library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
    #expect(library.tracks[1].path == "/Users/dj/Music/Ação & Cia #1.wav")
    #expect(library.tracks[1].value("Artist") == "Ação & Cia")
}

@Test func locationRoundTrips() {
    for path in ["/Users/dj/Music/Ação & Cia #1.wav", "/Volumes/LaCie/100% pista/emoji 🎧.mp3", "/a/b c/d?e=f;g.mp3", "/simples.flac"] {
        let location = RekordboxLibrary.location(forPath: path)
        #expect(location.hasPrefix("file://localhost/"))
        #expect(!location.contains(" "))
        #expect(!location.contains("#"))
        #expect(!location.contains("?"))
        #expect(!location.contains("&"))
        #expect(RekordboxLibrary.path(fromLocation: location) == path)
    }
    #expect(RekordboxLibrary.location(forPath: "/a/100% b.mp3").contains("100%25%20b"))
    #expect(RekordboxLibrary.path(fromLocation: "http://site/a.mp3") == nil)
    #expect(RekordboxLibrary.path(fromLocation: "file:///Users/dj/a.mp3") == "/Users/dj/a.mp3")
}

@Test func matchesPathIgnoringCaseAndAccentForm() throws {
    let library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
    #expect(library.track(forPath: "/users/DJ/music/com cues.MP3")?.trackID == "11")
    // A mesma pasta com os acentos "desmontados", como o Finder às vezes entrega.
    let decomposed = "/Users/dj/Music/Ac\u{0327}a\u{0303}o & Cia #1.wav"
    #expect(decomposed.unicodeScalars.count > "/Users/dj/Music/Ação & Cia #1.wav".unicodeScalars.count)
    #expect(library.track(forPath: decomposed)?.trackID == "12")
    #expect(library.track(forPath: "/Users/dj/Music/outra.mp3") == nil)
}

@Test func trackWithoutLocationIsKeptButNeverMatches() throws {
    let library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
    #expect(library.tracks[2].path == nil)
    #expect(library.tracks[2].value("Name") == "Sem lugar")
    #expect(library.track(forPath: "") == nil)
}

@Test func otherXMLIsRefused() {
    #expect(throws: RekordboxError.notRekordboxXML) { try RekordboxLibrary(data: Data("<html><body/></html>".utf8)) }
    #expect(throws: RekordboxError.notRekordboxXML) { try RekordboxLibrary(data: Data([0, 1, 2, 3, 0xFF])) }
    #expect(throws: RekordboxError.notRekordboxXML) { try RekordboxLibrary(data: Data()) }
}

@Test func unknownAttributesComeBack() throws {
    let library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
    let first = library.tracks[0]
    #expect(first.attributes.first == XMLAttribute(name: "TrackID", value: "11"))
    #expect(first.attributes.contains(XMLAttribute(name: "MeuAtributo", value: "fica")))
    #expect(first.marks[1].attributes.map(\.name) == ["Name", "Type", "Start", "Num", "Red", "Green", "Blue"])
    #expect(try RekordboxLibrary(data: Data("<DJ_PLAYLISTS Version=\"1.0.0\"></DJ_PLAYLISTS>".utf8)).tracks.isEmpty)
}


@Test func xmlMadeByClaveIsRefused() {
    // O arquivo que o Clave gera fica ao lado do exportado pelo dono. Se ele for escolhido por engano,
    // nenhuma faixa "tem cue no rekordbox" e tudo iria por cima.
    let own = rekordboxSample.replacingOccurrences(of: "<PRODUCT Name=\"rekordbox\" Version=\"7.0.5\" Company=\"AlphaTheta\"/>", with: "<PRODUCT Name=\"Clave\" Version=\"0.3\" Company=\"\"/>")
    #expect(own != rekordboxSample)
    #expect(throws: RekordboxError.madeByClave) { try RekordboxLibrary(data: Data(own.utf8)) }
}

@Test func absurdNumbersDoNotCrash() throws {
    let xml = """
    <DJ_PLAYLISTS Version="1.0.0"><COLLECTION Entries="1">
      <TRACK TrackID="1" Location="file://localhost/a.mp3">
        <TEMPO Inizio="nan" Bpm="120"/><TEMPO Inizio="0" Bpm="inf"/><TEMPO Inizio="1.5" Bpm="128"/>
        <POSITION_MARK Type="nan" Num="inf"/><POSITION_MARK Type="1e30" Num="-1e30"/><POSITION_MARK Type="4" Num="3"/>
      </TRACK>
    </COLLECTION></DJ_PLAYLISTS>
    """
    let track = try #require(try RekordboxLibrary(data: Data(xml.utf8)).tracks.first)
    #expect(track.tempos.map(\.bpm) == [128])
    #expect(track.marks.map(\.type) == [0, 0, 4])
    #expect(track.marks.map(\.num) == [-1, -1, 3])
}

@Test func locationWithStrayPercentStillMatches() throws {
    // Um "%" que não é código (pasta "100% pista") não pode impedir a faixa de ser reconhecida.
    #expect(RekordboxLibrary.path(fromLocation: "file://localhost/Users/dj/100% pista/a%20b%C3%A7.mp3") == "/Users/dj/100% pista/a bç.mp3")
    #expect(RekordboxLibrary.path(fromLocation: "file://localhost/a%2.mp3") == "/a%2.mp3")
    #expect(RekordboxLibrary.path(fromLocation: "file://localhost/fim%") == "/fim%")
}
