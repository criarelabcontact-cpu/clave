import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

/// As quatro faixas dos testes: A já tem cues no rekordbox; B está lá sem cues; C e D não estão.
private struct Scene {
    let library: RekordboxLibrary
    let a: ExportTrack, b: ExportTrack, c: ExportTrack, d: ExportTrack
    var all: [ExportTrack] { [a, b, c, d] }

    init(cTitle: String = "Nova", cPath: String = "/Users/dj/Music/Nova.flac", cCues: [Double] = [5.5]) throws {
        library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
        let store = try makeStore()
        func add(_ path: String, _ title: String, cues: [Double]) throws -> ExportTrack {
            var metadata = FileMetadata()
            metadata.title = title
            metadata.artist = "Artista do Clave"
            let track = try #require(try store.add(path: path, metadata: metadata, duration: 180))
            try store.saveAnalysis(sampleAnalysis(bpm: 124, key: "6A", energy: 6, cueTimes: cues), for: track.id)
            return ExportTrack(track: try #require(try store.track(id: track.id)), cues: try store.cues(for: track.id))
        }
        a = try add("/Users/dj/Music/Com cues.mp3", "Com cues", cues: [0, 30.2, 64])
        b = try add("/Users/dj/Music/Ação & Cia #1.wav", "Sem cues", cues: [10.03, 61.0])
        c = try add(cPath, cTitle, cues: cCues)
        d = try add("/Users/dj/Music/Sem nada.mp3", "Sem nada", cues: [])
    }

    func export(_ options: RekordboxExportOptions = RekordboxExportOptions(), playlists: [ExportPlaylist] = [],
                display: KeyDisplay = .code) -> (xml: Data, summary: RekordboxExportSummary) {
        RekordboxExport.make(library: library, tracks: all, playlists: playlists, options: options, display: display)
    }
}

private func read(_ xml: Data) throws -> RekordboxLibrary { try RekordboxLibrary(data: xml, allowingClaveOutput: true) }
private func text(_ xml: Data) -> String { String(decoding: xml, as: UTF8.self) }
private func starts(_ track: RekordboxTrack) -> [String] {
    track.marks.compactMap { mark in mark.attributes.first { $0.name == "Start" }?.value }
}
/// Os nós de playlist do XML gerado, como "nome[chaves]" e "pasta{…}".
private func outline(_ xml: Data) throws -> String {
    let root = try #require(try XMLDocument(data: xml).rootElement()?.elements(forName: "PLAYLISTS").first?.elements(forName: "NODE").first)
    func describe(_ node: XMLElement) -> String {
        let name = node.attribute(forName: "Name")?.stringValue ?? ""
        if node.attribute(forName: "Type")?.stringValue == "1" {
            let keys = node.elements(forName: "TRACK").compactMap { $0.attribute(forName: "Key")?.stringValue }
            #expect(node.attribute(forName: "Entries")?.stringValue == String(keys.count))
            #expect(node.attribute(forName: "KeyType")?.stringValue == "0")
            return "\(name)[\(keys.joined(separator: ","))]"
        }
        let children = node.elements(forName: "NODE")
        #expect(node.attribute(forName: "Count")?.stringValue == String(children.count))
        return "\(name){\(children.map(describe).joined(separator: " "))}"
    }
    return describe(root)
}

@Test func exportsCuesKeyAndPlaylist() throws {
    let scene = try Scene()
    let result = scene.export()
    #expect(text(result.xml).hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<DJ_PLAYLISTS Version=\"1.0.0\">"))
    #expect(text(result.xml).contains("<PRODUCT Name=\"Clave\""))
    let out = try read(result.xml)
    #expect(out.tracks.map(\.trackID) == ["12", "14"])
    let b = try #require(out.track(forPath: scene.b.track.path))
    #expect(b.value("Tonality") == "6A")
    #expect(b.value("Name") == "Sem cues")
    #expect(b.value("Artist") == "Ação & Cia")
    #expect(b.tempos.map(\.bpm) == [120, 150])
    #expect(b.marks.map(\.num) == [0, 1])
    #expect(b.marks.allSatisfy { $0.type == 0 })
    #expect(try outline(result.xml) == "ROOT{Clave Cues[12,14]}")
}

@Test func trackWithCuesInRekordboxStaysOut() throws {
    let scene = try Scene()
    let result = scene.export()
    #expect(try read(result.xml).track(forPath: scene.a.track.path) == nil)
    #expect(result.summary.keptExistingCues == 1)
}

@Test func replaceOptionSwapsOnlyCueMarks() throws {
    let scene = try Scene()
    var options = RekordboxExportOptions()
    options.replaceExistingCues = true
    let a = try #require(try read(scene.export(options).xml).track(forPath: scene.a.track.path))
    // O loop do dono (hot cue B) fica; os cues dele saem; os do Clave usam as letras livres.
    #expect(a.marks.map { "\($0.type):\($0.num)" } == ["4:1", "0:0", "0:2", "0:3"])
    #expect(a.value("Tonality") == "6A")
    #expect(a.value("MeuAtributo") == "fica")
    #expect(a.tempos.count == 1)
}

@Test func cuesSnapToTheRekordboxGrid() throws {
    let scene = try Scene()
    let b = try #require(try read(scene.export().xml).track(forPath: scene.b.track.path))
    // Grade do rekordbox: 120 BPM a partir de 0,05 s; 150 BPM a partir de 60,05 s.
    #expect(starts(b) == ["10.050", "60.850"])
    let tempos = scene.library.tracks[1].tempos
    #expect(abs(RekordboxExport.snap(0.01, to: tempos) - 0.05) < 1e-9)
    #expect(abs(RekordboxExport.snap(59.9, to: tempos) - 60.05) < 1e-9)
    #expect(abs(RekordboxExport.snap(59.7, to: tempos) - 59.55) < 1e-9)
    #expect(RekordboxExport.snap(12.34, to: []) == 12.34)
}

@Test func newTrackGetsItsOwnEntryWithoutTempo() throws {
    let scene = try Scene()
    let result = scene.export()
    let c = try #require(try read(result.xml).track(forPath: scene.c.track.path))
    #expect(c.trackID == "14")
    #expect(c.value("Name") == "Nova")
    #expect(c.value("Artist") == "Artista do Clave")
    #expect(c.value("Kind") == "FLAC File")
    #expect(c.value("TotalTime") == "200")
    #expect(c.value("AverageBpm") == "124.00")
    #expect(c.value("Tonality") == "6A")
    #expect(c.tempos.isEmpty)
    #expect(starts(c) == ["5.500"])
    #expect(result.summary.newToRekordbox == 1)
}

@Test func memoryAndBothKinds() throws {
    let scene = try Scene()
    var options = RekordboxExportOptions()
    options.cueKind = .memory
    let memory = try #require(try read(scene.export(options).xml).track(forPath: scene.b.track.path))
    #expect(memory.marks.map(\.num) == [-1, -1])
    #expect(memory.marks.allSatisfy { mark in !mark.attributes.contains { $0.name == "Red" } })
    options.cueKind = .both
    let both = try #require(try read(scene.export(options).xml).track(forPath: scene.c.track.path))
    #expect(both.marks.map(\.num).sorted() == [-1, 0])
}

@Test func keyFollowsTheNotation() throws {
    let scene = try Scene()
    let name = MusicalKey(code: "6A")!.name
    #expect(try read(scene.export(display: .name).xml).tracks.first?.value("Tonality") == name)
    #expect(try read(scene.export(display: .both).xml).tracks.first?.value("Tonality") == "6A")
}

@Test func playlistsKeepOrderFoldersAndUniqueNames() throws {
    let scene = try Scene()
    let ids = (a: scene.a.track.id, b: scene.b.track.id, c: scene.c.track.id, d: scene.d.track.id)
    let playlists = [
        ExportPlaylist(name: "Sets", isFolder: true, trackIDs: [], children: [
            ExportPlaylist(name: "Abertura", isFolder: false, trackIDs: [ids.b, ids.a, ids.d], children: []),
            ExportPlaylist(name: "Abertura", isFolder: false, trackIDs: [ids.c], children: []),
        ]),
        ExportPlaylist(name: "Solta", isFolder: false, trackIDs: [ids.c, ids.b], children: []),
    ]
    let result = scene.export(playlists: playlists)
    #expect(try outline(result.xml) == "ROOT{Clave Cues[12,14] Clave{Sets{Abertura[12,11,15] Abertura (2)[14]} Solta[14,12]}}")
    #expect(result.summary.playlists == 3)

    // A faixa A já tem cues no rekordbox: entra na playlist, mas a ficha dela vai como veio.
    let out = try read(result.xml)
    let a = try #require(out.track(forPath: scene.a.track.path))
    #expect(a == scene.library.tracks[0])
    // A faixa D não tem cues nem está no rekordbox: entra como faixa nova, sem marcas.
    let d = try #require(out.track(forPath: scene.d.track.path))
    #expect(d.trackID == "15")
    #expect(d.marks.isEmpty)

    var options = RekordboxExportOptions()
    options.includePlaylists = false
    #expect(try outline(scene.export(options, playlists: playlists).xml) == "ROOT{Clave Cues[12,14]}")
}

@Test func outputIsWellFormedWithOddCharacters() throws {
    let title = "Nova <faixa> & \"aspas\" 'simples' 🎧"
    let path = "/Users/dj/Music/Pasta & <cia>/100% \"novo\" #2 🎧.flac"
    let scene = try Scene(cTitle: title, cPath: path)
    let out = try read(scene.export().xml)
    let c = try #require(out.track(forPath: path))
    #expect(c.value("Name") == title)
    #expect(c.path == path)
}

@Test func atMostEightCues() throws {
    let scene = try Scene(cCues: (0..<10).map { Double($0) * 10 })
    #expect(scene.c.cues.count == 10)
    let c = try #require(try read(scene.export().xml).track(forPath: scene.c.track.path))
    #expect(c.marks.map(\.num) == Array(0..<8))
}

@Test func summaryCounts() throws {
    let scene = try Scene()
    #expect(scene.export().summary == RekordboxExportSummary(exported: 2, keptExistingCues: 1, newToRekordbox: 1, withoutCues: 1, playlists: 0))
    var options = RekordboxExportOptions()
    options.replaceExistingCues = true
    #expect(scene.export(options).summary.exported == 3)
    #expect(RekordboxExportOptions() == RekordboxExportOptions(cueKind: .hot, replaceExistingCues: false, includePlaylists: true))
}

@Test func oggStaysOutBecauseRekordboxDoesNotReadIt() throws {
    let library = try RekordboxLibrary(data: Data(rekordboxSample.utf8))
    let store = try makeStore()
    func add(_ path: String) throws -> ExportTrack {
        var metadata = FileMetadata()
        metadata.title = path
        let track = try #require(try store.add(path: path, metadata: metadata, duration: 100))
        try store.saveAnalysis(sampleAnalysis(cueTimes: [1, 2]), for: track.id)
        return ExportTrack(track: try #require(try store.track(id: track.id)), cues: try store.cues(for: track.id))
    }
    let ogg = try add("/Users/dj/Music/Livre.ogg")
    let mp3 = try add("/Users/dj/Music/Normal.mp3")
    let playlists = [ExportPlaylist(name: "Set", isFolder: false, trackIDs: [ogg.track.id, mp3.track.id], children: [])]
    let result = RekordboxExport.make(library: library, tracks: [ogg, mp3], playlists: playlists,
                                      options: RekordboxExportOptions(), display: .code)
    #expect(result.summary.unsupportedFormat == 1)
    #expect(result.summary.exported == 1)
    let out = try RekordboxLibrary(data: result.xml, allowingClaveOutput: true)
    #expect(out.track(forPath: ogg.track.path) == nil)
    #expect(out.tracks.count == 1)
    #expect(String(decoding: result.xml, as: UTF8.self).contains("<NODE Name=\"Set\" Type=\"1\" KeyType=\"0\" Entries=\"1\">"))
}


@Test func repeatedPlaylistNamesAlwaysEndUpUnique() throws {
    let scene = try Scene()
    let id = scene.b.track.id
    let playlists = ["A", "A (2)", "a", "A"].map { ExportPlaylist(name: $0, isFolder: false, trackIDs: [id], children: []) }
    let xml = scene.export(playlists: playlists).xml
    let folder = try #require(try XMLDocument(data: xml).rootElement()?.elements(forName: "PLAYLISTS").first?
        .elements(forName: "NODE").first?.elements(forName: "NODE").last)
    let names = folder.elements(forName: "NODE").compactMap { $0.attribute(forName: "Name")?.stringValue }
    #expect(names.count == 4)
    #expect(Set(names.map { $0.lowercased() }).count == 4)
    #expect(names.first == "A")
}
