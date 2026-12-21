import ClaveEngine
import ClaveTags
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveLibrary

private func exportTrack(_ store: TrackStore, _ url: URL, cues: [Double]) throws -> ExportTrack {
    var metadata = FileMetadata()
    metadata.title = url.lastPathComponent
    let track = try #require(try store.add(path: url.path, metadata: metadata, duration: 1))
    try store.saveAnalysis(sampleAnalysis(cueTimes: cues), for: track.id)
    return ExportTrack(track: try #require(try store.track(id: track.id)), cues: try store.cues(for: track.id))
}

private func seratoCues(_ url: URL) throws -> [Int] {
    guard let data = try TagFile.read(url: url).seratoMarkers2 else { return [] }
    return try SeratoMarkers2(frameData: data).cues.map(\.milliseconds)
}

@Test func writesCuesIntoMp3AndAiffWithIdenticalAudio() throws {
    let folder = try Fixtures.folder()
    let store = try makeStore()
    let files = [try Fixtures.mp3(in: folder), try Fixtures.aiff(in: folder)]
    let digests = try files.map { try AudioIdentity.decodedDigest(url: $0).digest }
    let tracks = try files.map { try exportTrack(store, $0, cues: [0.5, 0.25, 0.75]) }

    let summary = SeratoExport.writeCues(tracks, replaceExisting: false)
    #expect(summary == SeratoSummary(written: 2))
    for (file, digest) in zip(files, digests) {
        #expect(try seratoCues(file) == [250, 500, 750])
        #expect(try AudioIdentity.decodedDigest(url: file).digest == digest)
    }
    // Gravar de novo o mesmo não mexe em arquivo nenhum.
    let hashes = try files.map { try Fixtures.sha($0) }
    #expect(SeratoExport.writeCues(tracks, replaceExisting: true) == SeratoSummary(unchanged: 2))
    #expect(try files.map { try Fixtures.sha($0) } == hashes)
}

@Test func fileWithSeratoCuesStaysOut() throws {
    let folder = try Fixtures.folder()
    let store = try makeStore()
    let url = try Fixtures.mp3(in: folder)
    var mine = SeratoMarkers2()
    mine.replaceCues([SeratoMarkers2.Cue(index: 0, milliseconds: 111, name: "do dono")])
    var seed = TagChanges()
    seed.seratoMarkers2 = .set(mine.frameData())
    try SafeTagWriter.apply(seed, to: url)
    let track = try exportTrack(store, url, cues: [0.5])

    let before = try Fixtures.sha(url)
    #expect(SeratoExport.writeCues([track], replaceExisting: false) == SeratoSummary(keptExistingCues: 1))
    #expect(try Fixtures.sha(url) == before)

    #expect(SeratoExport.writeCues([track], replaceExisting: true) == SeratoSummary(written: 1))
    #expect(try seratoCues(url) == [500])
}

@Test func otherFormatsAreCountedNotWritten() throws {
    let folder = try Fixtures.folder()
    let store = try makeStore()
    let files = [try Fixtures.wav(in: folder), try Fixtures.flac(in: folder), try Fixtures.m4a(in: folder)]
    let hashes = try files.map { try Fixtures.sha($0) }
    var tracks = try files.map { try exportTrack(store, $0, cues: [0.5]) }
    tracks.append(try exportTrack(store, try Fixtures.mp3(in: folder, name: "sem-cues.mp3"), cues: []))
    let gone = try exportTrack(store, try Fixtures.mp3(in: folder, name: "sumiu.mp3"), cues: [0.5])
    try FileManager.default.removeItem(at: gone.track.url)
    tracks.append(gone)

    let summary = SeratoExport.writeCues(tracks, replaceExisting: false)
    #expect(summary.unsupportedFormat == 3)
    #expect(summary.withoutCues == 1)
    #expect(summary.written == 0)
    #expect(summary.failures.map(\.result) == [.failed("Arquivo não encontrado.")])
    #expect(try files.map { try Fixtures.sha($0) } == hashes)
}

@Test func crateListsPathsInUtf16() {
    let data = [UInt8](SeratoExport.crateData(paths: ["Music/Ação.mp3", "Music/b.wav"]))
    func utf16(_ text: String) -> [UInt8] { text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } }
    let version = utf16("1.0/Serato ScratchLive Crate")
    #expect(Array(data.prefix(8 + version.count)) == Array("vrsn".utf8) + [0, 0, 0, UInt8(version.count)] + version)
    let first = utf16("Music/Ação.mp3")
    let record = Array("otrk".utf8) + [0, 0, 0, UInt8(8 + first.count)] + Array("ptrk".utf8) + [0, 0, 0, UInt8(first.count)] + first
    #expect(Data(data).range(of: Data(record)) != nil)
    #expect(String(decoding: data, as: UTF8.self).components(separatedBy: "otrk").count == 3)
}

@Test func cratesGoOnlyToTheSameVolume() throws {
    let folder = try Fixtures.folder()
    let store = try makeStore()
    let here = try exportTrack(store, try Fixtures.mp3(in: folder), cues: [])
    var metadata = FileMetadata()
    metadata.title = "Longe"
    let far = ExportTrack(track: try #require(try store.add(path: "/Volumes/OutroDisco/Longe.mp3", metadata: metadata, duration: 1)), cues: [])
    let playlists = [
        ExportPlaylist(name: "Sets", isFolder: true, trackIDs: [], children: [
            ExportPlaylist(name: "Sexta/Sábado", isFolder: false, trackIDs: [here.track.id, far.track.id], children: []),
        ]),
        ExportPlaylist(name: "Solta", isFolder: false, trackIDs: [here.track.id], children: []),
    ]
    let serato = folder.appendingPathComponent("_Serato_")
    let result = try SeratoExport.writeCrates(playlists, tracks: [here, far], seratoFolder: serato)
    #expect(result.crates == 2)
    #expect(result.skippedOtherVolume == 1)
    let names = try FileManager.default.contentsOfDirectory(atPath: serato.appendingPathComponent("Subcrates").path).sorted()
    #expect(names == ["Clave%%Sets%%Sexta-Sábado.crate", "Clave%%Solta.crate"])
    let crate = try Data(contentsOf: serato.appendingPathComponent("Subcrates/Clave%%Solta.crate"))
    // O caminho vai relativo à raiz do disco, sem a barra do começo.
    let relative = String(here.track.path.dropFirst()).utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    #expect(crate.range(of: Data(relative)) != nil)
    #expect(crate.range(of: Data("/".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } + relative)) == nil)
}
