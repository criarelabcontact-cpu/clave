import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

/// Um collection.nml como o do Traktor: uma faixa só com a marca de grade, uma com cue do dono, uma num HD externo.
private let traktorSample = """
<?xml version="1.0" encoding="UTF-8" standalone="no" ?>
<NML VERSION="19"><HEAD COMPANY="www.native-instruments.com" PROGRAM="Traktor"></HEAD>
<MUSICFOLDERS></MUSICFOLDERS>
<COLLECTION ENTRIES="3">
<ENTRY MODIFIED_DATE="2026/1/1" TITLE="Sem cues" ARTIST="A"><LOCATION DIR="/:Users/:dj/:Music/:" FILE="Sem cues.mp3" VOLUME="Macintosh HD" VOLUMEID="Macintosh HD"></LOCATION><INFO BITRATE="320000" KEY="8m"></INFO><TEMPO BPM="124.000000" BPM_QUALITY="100.000000"></TEMPO><CUE_V2 NAME="AutoGrid" DISPL_ORDER="0" TYPE="4" START="53.500000" LEN="0.000000" REPEATS="-1" HOTCUE="0"></CUE_V2></ENTRY>
<ENTRY TITLE="Com cues"><LOCATION DIR="/:Users/:dj/:Music/:" FILE="Com cues.mp3" VOLUME="Macintosh HD" VOLUMEID="Macintosh HD"></LOCATION><CUE_V2 NAME="n.n." DISPL_ORDER="0" TYPE="0" START="1000.000000" LEN="0.000000" REPEATS="-1" HOTCUE="1"></CUE_V2><CUE_V2 NAME="volta" DISPL_ORDER="0" TYPE="5" START="2000.000000" LEN="4000.000000" REPEATS="-1" HOTCUE="2"></CUE_V2></ENTRY>
<ENTRY TITLE="No HD"><LOCATION DIR="/:Sets/:" FILE="Ação &amp; Cia.wav" VOLUME="LaCie" VOLUMEID="LaCie"></LOCATION></ENTRY>
</COLLECTION>
<SETS ENTRIES="0"></SETS>
<PLAYLISTS><NODE TYPE="FOLDER" NAME="$ROOT"><SUBNODES COUNT="1"><NODE TYPE="PLAYLIST" NAME="Do dono"><PLAYLIST ENTRIES="1" TYPE="LIST" UUID="aaaabbbbccccddddeeeeffff00001111"><ENTRY><PRIMARYKEY TYPE="TRACK" KEY="Macintosh HD/:Users/:dj/:Music/:Sem cues.mp3"></PRIMARYKEY></ENTRY></PLAYLIST></NODE></SUBNODES></NODE></PLAYLISTS>
</NML>
"""

private struct Tracks {
    let plain: ExportTrack, marked: ExportTrack, external: ExportTrack, unknown: ExportTrack
    var all: [ExportTrack] { [plain, marked, external, unknown] }

    init() throws {
        let store = try makeStore()
        func add(_ path: String, cues: [Double]) throws -> ExportTrack {
            var metadata = FileMetadata()
            metadata.title = path
            let track = try #require(try store.add(path: path, metadata: metadata, duration: 100))
            try store.saveAnalysis(sampleAnalysis(cueTimes: cues), for: track.id)
            return ExportTrack(track: try #require(try store.track(id: track.id)), cues: try store.cues(for: track.id))
        }
        plain = try add("/Users/dj/Music/Sem cues.mp3", cues: [30, 1.5])
        marked = try add("/Users/dj/Music/Com cues.mp3", cues: [8])
        external = try add("/Volumes/LaCie/Sets/Ação & Cia.wav", cues: [2])
        unknown = try add("/Users/dj/Music/Fora do Traktor.mp3", cues: [4])
    }
}

/// As marcas de uma faixa do NML, como "tipo:hotcue:início".
private func cues(_ nml: Data, title: String) throws -> [String] {
    let collection = try #require(try XMLDocument(data: nml).rootElement()?.elements(forName: "COLLECTION").first)
    let entry = try #require(collection.elements(forName: "ENTRY").first { $0.attribute(forName: "TITLE")?.stringValue == title })
    return entry.elements(forName: "CUE_V2").map {
        "\($0.attribute(forName: "TYPE")?.stringValue ?? ""):\($0.attribute(forName: "HOTCUE")?.stringValue ?? ""):\($0.attribute(forName: "START")?.stringValue ?? "")"
    }
}

private func playlistOutline(_ nml: Data) throws -> String {
    let root = try #require(try XMLDocument(data: nml).rootElement()?.elements(forName: "PLAYLISTS").first?.elements(forName: "NODE").first)
    func describe(_ node: XMLElement) -> String {
        let name = node.attribute(forName: "NAME")?.stringValue ?? ""
        if node.attribute(forName: "TYPE")?.stringValue == "PLAYLIST" {
            let list = node.elements(forName: "PLAYLIST").first
            let keys = (list?.elements(forName: "ENTRY") ?? []).compactMap {
                $0.elements(forName: "PRIMARYKEY").first?.attribute(forName: "KEY")?.stringValue
            }
            #expect(list?.attribute(forName: "ENTRIES")?.stringValue == String(keys.count))
            #expect(list?.attribute(forName: "UUID")?.stringValue?.count == 32)
            return "\(name)[\(keys.map { String($0.split(separator: ":").last ?? "") }.joined(separator: ","))]"
        }
        let subnodes = node.elements(forName: "SUBNODES").first
        let children = subnodes?.elements(forName: "NODE") ?? []
        #expect(subnodes?.attribute(forName: "COUNT")?.stringValue == String(children.count))
        return "\(name){\(children.map(describe).joined(separator: " "))}"
    }
    return describe(root)
}

@Test func buildsPathsFromLocation() {
    // No disco do sistema o caminho começa na raiz; nos outros discos, em /Volumes/Nome.
    #expect(TraktorExport.path(volume: "Macintosh HD", dir: "/:Users/:dj/:Music/:", file: "a.mp3", bootVolume: "Macintosh HD") == "/Users/dj/Music/a.mp3")
    #expect(TraktorExport.path(volume: "LaCie", dir: "/:", file: "a.mp3", bootVolume: "Macintosh HD") == "/Volumes/LaCie/a.mp3")
    #expect(TraktorExport.path(volume: "", dir: "/:x/:", file: "a.mp3", bootVolume: "Macintosh HD") == "/x/a.mp3")
}

@Test func addsHotcuesToMatchingEntries() throws {
    let tracks = try Tracks()
    let result = try TraktorExport.update(Data(traktorSample.utf8), tracks: tracks.all, playlists: [], replaceExisting: false)
    // A marca de grade do Traktor ocupa o botão 0 e fica; os cues do Clave usam os botões livres.
    #expect(try cues(result.nml, title: "Sem cues") == ["4:0:53.500000", "0:1:1500.000000", "0:2:30000.000000"])
    #expect(try cues(result.nml, title: "No HD") == ["0:0:2000.000000"])
    #expect(result.summary.updated == 2)
    #expect(result.summary.notInTraktor == 1)
}

@Test func entryWithCuesStaysOut() throws {
    let tracks = try Tracks()
    let kept = try TraktorExport.update(Data(traktorSample.utf8), tracks: tracks.all, playlists: [], replaceExisting: false)
    #expect(try cues(kept.nml, title: "Com cues") == ["0:1:1000.000000", "5:2:2000.000000"])
    #expect(kept.summary.keptExistingCues == 1)

    // Com "substituir", sai o cue do dono, o loop fica, e o cue do Clave usa um botão livre.
    let replaced = try TraktorExport.update(Data(traktorSample.utf8), tracks: tracks.all, playlists: [], replaceExisting: true)
    #expect(try cues(replaced.nml, title: "Com cues") == ["5:2:2000.000000", "0:0:8000.000000"])
    #expect(replaced.summary.updated == 3)

    // Rodar de novo sobre o resultado não duplica nada.
    let again = try TraktorExport.update(kept.nml, tracks: tracks.all, playlists: [], replaceExisting: false)
    #expect(try cues(again.nml, title: "Sem cues").count == 3)
    #expect(again.summary.updated == 0)
    #expect(again.summary.keptExistingCues == 3)
}

@Test func playlistsOnlyWithTracksTraktorKnows() throws {
    let tracks = try Tracks()
    let playlists = [
        ExportPlaylist(name: "Sets", isFolder: true, trackIDs: [], children: [
            ExportPlaylist(name: "Abertura", isFolder: false, trackIDs: [tracks.plain.track.id, tracks.unknown.track.id], children: []),
        ]),
        ExportPlaylist(name: "Solta", isFolder: false, trackIDs: [tracks.external.track.id, tracks.marked.track.id], children: []),
    ]
    let result = try TraktorExport.update(Data(traktorSample.utf8), tracks: tracks.all, playlists: playlists, replaceExisting: false)
    #expect(try playlistOutline(result.nml) == "$ROOT{Do dono[Sem cues.mp3] Clave{Sets{Abertura[Sem cues.mp3]} Solta[Ação & Cia.wav,Com cues.mp3]}}")
    #expect(result.summary.playlists == 2)
    #expect(String(decoding: result.nml, as: UTF8.self).contains("KEY=\"LaCie/:Sets/:Ação &amp; Cia.wav\""))
    // Rodar de novo troca a pasta Clave, não cria outra.
    let again = try TraktorExport.update(result.nml, tracks: tracks.all, playlists: playlists, replaceExisting: false)
    #expect(try playlistOutline(again.nml) == playlistOutline(result.nml))
}

@Test func applyMakesABackupFirst() throws {
    let folder = try TestAudio.temporaryFolder()
    let collection = folder.appendingPathComponent("collection.nml")
    try Data(traktorSample.utf8).write(to: collection)
    let tracks = try Tracks()
    let summary = try TraktorExport.apply(to: collection, tracks: tracks.all, playlists: [], replaceExisting: false)
    #expect(summary.updated == 2)
    #expect(summary.backupName.hasPrefix("collection.nml.clave-"))
    #expect(summary.backupName.hasSuffix(".bak"))
    #expect(try Data(contentsOf: folder.appendingPathComponent(summary.backupName)) == Data(traktorSample.utf8))
    #expect(try cues(try Data(contentsOf: collection), title: "Sem cues").count == 3)

    // Nada a mudar: o arquivo não é tocado e não se cria outra cópia.
    let before = try Data(contentsOf: collection)
    let again = try TraktorExport.apply(to: collection, tracks: tracks.all, playlists: [], replaceExisting: false)
    #expect(again.backupName == "")
    #expect(try Data(contentsOf: collection) == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
}

@Test func brokenFileIsRefusedAndLeftAlone() throws {
    let folder = try TestAudio.temporaryFolder()
    let tracks = try Tracks()
    for content in ["<html><body/></html>", "<NML VERSION=\"19\"><COLLECTION", ""] {
        let file = folder.appendingPathComponent("collection.nml")
        try Data(content.utf8).write(to: file)
        #expect(throws: TraktorError.notTraktorCollection) {
            try TraktorExport.apply(to: file, tracks: tracks.all, playlists: [], replaceExisting: false)
        }
        #expect(try Data(contentsOf: file) == Data(content.utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["collection.nml"])
    }
}

@Test func resultIsStillXMLAndKeepsUnknownContent() throws {
    let tracks = try Tracks()
    let result = try TraktorExport.update(Data(traktorSample.utf8), tracks: tracks.all, playlists: [], replaceExisting: false)
    let text = String(decoding: result.nml, as: UTF8.self)
    for kept in ["COMPANY=\"www.native-instruments.com\"", "<MUSICFOLDERS", "KEY=\"8m\"", "BPM_QUALITY=\"100.000000\"", "<SETS ENTRIES=\"0\"", "NAME=\"AutoGrid\"", "NML VERSION=\"19\""] {
        #expect(text.contains(kept), "\(kept)")
    }
    #expect(try XMLDocument(data: result.nml).rootElement()?.name == "NML")
}


@Test func sameRelativePathOnTwoDisksGoesToTheRightEntry() throws {
    // A mesma pasta e o mesmo nome de arquivo no disco do Mac e num disco de backup: o cue é da faixa do Mac.
    let nml = """
    <?xml version="1.0" encoding="UTF-8" standalone="no" ?>
    <NML VERSION="19"><COLLECTION ENTRIES="2">
    <ENTRY TITLE="No backup"><LOCATION DIR="/:Users/:dj/:Music/:" FILE="Sem cues.mp3" VOLUME="Backup" VOLUMEID="Backup"></LOCATION></ENTRY>
    <ENTRY TITLE="No Mac"><LOCATION DIR="/:Users/:dj/:Music/:" FILE="Sem cues.mp3" VOLUME="Macintosh HD" VOLUMEID="Macintosh HD"></LOCATION></ENTRY>
    </COLLECTION></NML>
    """
    let tracks = try Tracks()
    let result = try TraktorExport.update(Data(nml.utf8), tracks: [tracks.plain], playlists: [], replaceExisting: false, bootVolume: "Macintosh HD")
    #expect(try cues(result.nml, title: "No Mac").count == 2)
    #expect(try cues(result.nml, title: "No backup").isEmpty)
    #expect(result.summary.updated == 1)
}

@Test func lineBreaksAndTabsInsideAttributesSurvive() throws {
    // Um comentário com várias linhas tem de voltar igual: sem isto, quem relê o arquivo troca a quebra por espaço.
    let nml = traktorSample.replacingOccurrences(of: "<ENTRY TITLE=\"Com cues\">", with: "<ENTRY TITLE=\"Com cues\" COMMENT=\"linha1&#10;linha2&#9;tab&#13;fim\">")
    #expect(nml != traktorSample)
    let tracks = try Tracks()
    let result = try TraktorExport.update(Data(nml.utf8), tracks: tracks.all, playlists: [], replaceExisting: false)
    let text = String(decoding: result.nml, as: UTF8.self)
    #expect(text.contains("COMMENT=\"linha1&#10;linha2&#9;tab&#13;fim\""))
    #expect(text.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>"))
    let entry = try #require(try XMLDocument(data: result.nml).rootElement()?.elements(forName: "COLLECTION").first?
        .elements(forName: "ENTRY").first { $0.attribute(forName: "TITLE")?.stringValue == "Com cues" })
    #expect(entry.attribute(forName: "COMMENT")?.stringValue == "linha1\nlinha2\ttab\rfim")
}
