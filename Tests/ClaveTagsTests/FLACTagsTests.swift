import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveTags

private func le32(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)] }
private func block(_ type: UInt8, _ data: [UInt8], last: Bool = false) -> [UInt8] {
    [type | (last ? 0x80 : 0), UInt8(data.count >> 16), UInt8((data.count >> 8) & 0xFF), UInt8(data.count & 0xFF)] + data
}
private func vorbis(vendor: String, _ entries: [String]) -> [UInt8] {
    var out = le32(vendor.utf8.count) + Array(vendor.utf8) + le32(entries.count)
    for entry in entries { out += le32(entry.utf8.count) + Array(entry.utf8) }
    return out
}
private let imageA = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9])
private let imageB = Data([0x89, 0x50, 0x4E, 0x47, 9, 8, 7, 6])
private let imageC = Data([0xFF, 0xD8, 0xFF, 0xE1, 5, 5, 5, 0xFF, 0xD9])

/// O áudio (tudo depois dos blocos de informação) de um FLAC.
private func audioBytes(_ url: URL) throws -> Data {
    let layout = try FLACTags.layout(try FileBytes(url: url))
    return try Data(contentsOf: url).dropFirst(layout.audioStart)
}

/// Remonta o FLAC de apoio com os blocos de informação que o teste quiser.
private func rebuilt(_ fixture: URL, to url: URL, prefix: [UInt8] = [], extraBlocks: [UInt8]) throws {
    let file = try FileBytes(url: fixture)
    let layout = try FLACTags.layout(file)
    let info = try #require(layout.blocks.first)
    let streamInfo = [UInt8](try file.exactly(at: info.offset + 4, count: info.size))
    let audio = [UInt8](try Data(contentsOf: fixture).dropFirst(layout.audioStart))
    try Data(prefix + Array("fLaC".utf8) + block(0, streamInfo) + extraBlocks + audio).write(to: url)
}

@Test func flacRoundTripAllFields() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.flac(in: folder)
    let destination = folder.appendingPathComponent("saida.flac")
    var changes = TagChanges()
    changes.title = "Título"
    changes.artist = "Artista"
    changes.album = "Álbum"
    changes.genre = "House"
    changes.comment = "8A - Energy 6"
    changes.grouping = "Energy 6"
    changes.label = "Selo"
    changes.key = "8A"
    changes.bpm = "124"
    try TagFile.write(changes, from: source, to: destination)

    var expected = TagData()
    expected.title = "Título"
    expected.artist = "Artista"
    expected.album = "Álbum"
    expected.genre = "House"
    expected.comment = "8A - Energy 6"
    expected.grouping = "Energy 6"
    expected.label = "Selo"
    expected.key = "8A"
    expected.bpm = "124"
    #expect(try TagFile.read(url: destination) == expected)
    #expect(try audioBytes(destination) == audioBytes(source))
    #expect(try Fixtures.decoded(destination) == Fixtures.decoded(source))
    let blocks = try FLACTags.layout(try FileBytes(url: destination)).blocks
    #expect(blocks.first?.type == 0)
    #expect(blocks.last?.type == 1)
    #expect(blocks.last?.size == FLACTags.padding)
}

@Test func flacKeepsUnknownBlocksAndVendor() throws {
    let folder = try Fixtures.folder()
    let source = folder.appendingPathComponent("montado.flac")
    let application: [UInt8] = Array("abcd".utf8) + [1, 2, 3, 4, 5]
    let comments = vorbis(vendor: "meu codificador 1.0", ["Title=Velho", "REPLAYGAIN_TRACK_GAIN=-3.00 dB", "description=texto antigo"])
    try rebuilt(try Fixtures.flac(in: folder), to: source, extraBlocks: block(2, application) + block(4, comments, last: true))
    #expect(try TagFile.read(url: source).title == "Velho")
    #expect(try TagFile.read(url: source).comment == "texto antigo")

    let destination = folder.appendingPathComponent("saida.flac")
    var changes = TagChanges()
    changes.title = "Novo"
    changes.comment = ""
    try TagFile.write(changes, from: source, to: destination)

    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Novo")
    #expect(tags.comment == "")
    let written = try Data(contentsOf: destination)
    #expect(written.range(of: Data(block(2, application))) != nil)
    #expect(written.range(of: Data("meu codificador 1.0".utf8)) != nil)
    #expect(written.range(of: Data("REPLAYGAIN_TRACK_GAIN=-3.00 dB".utf8)) != nil)
    #expect(written.range(of: Data("Velho".utf8)) == nil)
    #expect(written.range(of: Data("texto antigo".utf8)) == nil)
    #expect(try audioBytes(destination) == audioBytes(source))
    #expect(try Fixtures.decoded(destination) == Fixtures.decoded(source))
}

@Test func flacCoverAndBackup() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.flac(in: folder)
    let first = folder.appendingPathComponent("um.flac")
    let second = folder.appendingPathComponent("dois.flac")
    let third = folder.appendingPathComponent("tres.flac")
    var changes = TagChanges()
    changes.artwork = .set(imageA)
    changes.backupArtwork = .set(imageB)
    changes.coverMark = "dark"
    try TagFile.write(changes, from: source, to: first)
    var tags = try TagFile.read(url: first)
    #expect(tags.artwork == imageA)
    #expect(tags.backupArtwork == imageB)
    #expect(tags.coverMark == "dark")

    var replace = TagChanges()
    replace.artwork = .set(imageC)
    try TagFile.write(replace, from: first, to: second)
    tags = try TagFile.read(url: second)
    #expect(tags.artwork == imageC)
    #expect(tags.backupArtwork == imageB)
    #expect(try FLACTags.layout(try FileBytes(url: second)).blocks.filter { $0.type == 6 }.count == 2)

    var restore = TagChanges()
    restore.artwork = .set(imageB)
    restore.backupArtwork = .remove
    restore.coverMark = ""
    try TagFile.write(restore, from: second, to: third)
    tags = try TagFile.read(url: third)
    #expect(tags.artwork == imageB)
    #expect(tags.backupArtwork == nil)
    #expect(tags.coverMark == "")
    #expect(try Fixtures.decoded(third) == Fixtures.decoded(source))
}

@Test func flacRefusesHugeCover() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.flac(in: folder)
    let destination = folder.appendingPathComponent("saida.flac")
    var changes = TagChanges()
    changes.artwork = .set(Data(count: 17 * 1024 * 1024))
    #expect(throws: TagError.tooLarge) { try TagFile.write(changes, from: source, to: destination) }
    #expect(!FileManager.default.fileExists(atPath: destination.path))
}

@Test func flacUnicode() throws {
    let folder = try Fixtures.folder()
    let destination = folder.appendingPathComponent("saida.flac")
    var changes = TagChanges()
    changes.title = "Coração"
    changes.artist = "Дискотека"
    changes.comment = "🔥 pista"
    try TagFile.write(changes, from: try Fixtures.flac(in: folder), to: destination)
    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Coração")
    #expect(tags.artist == "Дискотека")
    #expect(tags.comment == "🔥 pista")
}

@Test func flacWithLeadingID3KeepsIt() throws {
    let folder = try Fixtures.folder()
    var id3 = ID3Tag()
    var old = TagChanges()
    old.title = "na tag errada"
    id3.apply(old)
    let prefix = [UInt8](id3.serialized(padding: 16))
    let source = folder.appendingPathComponent("com-id3.flac")
    try rebuilt(try Fixtures.flac(in: folder), to: source, prefix: prefix, extraBlocks: block(1, [0, 0, 0, 0], last: true))
    #expect(try TagFormat.detect(url: source) == .flac)

    let destination = folder.appendingPathComponent("saida.flac")
    var changes = TagChanges()
    changes.title = "Certo"
    try TagFile.write(changes, from: source, to: destination)
    let written = [UInt8](try Data(contentsOf: destination))
    #expect(written.starts(with: prefix + Array("fLaC".utf8)))
    #expect(try TagFile.read(url: destination).title == "Certo")
    #expect(try audioBytes(destination) == audioBytes(source))
}

@Test func flacBrokenBlocksAreRefused() throws {
    let folder = try Fixtures.folder()
    let whole = try Data(contentsOf: Fixtures.flac(in: folder))
    let cut = folder.appendingPathComponent("cortado.flac")
    try whole.prefix(20).write(to: cut)
    #expect(throws: TagError.self) { try TagFile.read(url: cut) }
}
