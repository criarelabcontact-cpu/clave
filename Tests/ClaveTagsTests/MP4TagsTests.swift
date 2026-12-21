import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveTags

private func be32(_ n: Int) -> [UInt8] { [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)] }
private func int32(_ bytes: [UInt8], _ at: Int) -> Int {
    Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
}
private func box(_ type: String, _ body: [UInt8]) -> [UInt8] { be32(8 + body.count) + Array(type.utf8) + body }
private let imageA = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9])
private let imageB = Data([0x89, 0x50, 0x4E, 0x47, 9, 8, 7, 6])
private let imageC = Data([0xFF, 0xD8, 0xFF, 0xE1, 5, 5, 5, 0xFF, 0xD9])

private struct Box {
    let type: String
    let start: Int
    let end: Int
}

/// Leitura de caixas feita pelo próprio teste (só tamanhos de 32 bits, que é o que os arquivos de apoio têm).
private func boxes(_ bytes: [UInt8], _ from: Int, _ to: Int) -> [Box] {
    var found: [Box] = []
    var offset = from
    while offset + 8 <= to {
        let size = int32(bytes, offset)
        guard size >= 8, offset + size <= to else { break }
        found.append(Box(type: String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self), start: offset, end: offset + size))
        offset += size
    }
    return found
}

/// Reescreve o arquivo com o índice (`moov`) antes ou depois do áudio, corrigindo as posições dos pedaços.
private func relocatingMoov(_ source: URL, toFront: Bool, to url: URL) throws {
    var bytes = [UInt8](try Data(contentsOf: source))
    let top = boxes(bytes, 0, bytes.count)
    let moov = try #require(top.first { $0.type == "moov" })
    let others = top.filter { $0.type != "moov" }
    let order = toFront ? [others[0], moov] + others.dropFirst() : others + [moov]
    var newStart: [Int: Int] = [:]
    var cursor = 0
    for item in order {
        newStart[item.start] = cursor
        cursor += item.end - item.start
    }
    func moved(_ position: Int) -> Int {
        guard let home = top.first(where: { $0.start <= position && position < $0.end }) else { return position }
        return position + newStart[home.start]! - home.start
    }
    func patch(_ from: Int, _ to: Int) {
        for child in boxes(bytes, from, to) {
            if ["trak", "mdia", "minf", "stbl"].contains(child.type) { patch(child.start + 8, child.end) }
            if child.type == "stco" {
                let count = int32(bytes, child.start + 12)
                for index in 0..<count {
                    let at = child.start + 16 + index * 4
                    bytes.replaceSubrange(at..<at + 4, with: be32(moved(int32(bytes, at))))
                }
            }
        }
    }
    patch(moov.start + 8, moov.end)
    var out: [UInt8] = []
    for item in order { out += bytes[item.start..<item.end] }
    try Data(out).write(to: url)
}

private func order(_ url: URL) throws -> [String] {
    try MP4Tags.topLevel(try FileBytes(url: url)).map(\.type)
}

private func allFields() -> (TagChanges, TagData) {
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
    return (changes, expected)
}

@Test func m4aRoundTripAllFields() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.m4a(in: folder)
    let destination = folder.appendingPathComponent("saida.m4a")
    let (changes, expected) = allFields()
    try TagFile.write(changes, from: source, to: destination)
    #expect(try TagFile.read(url: destination) == expected)

    let again = folder.appendingPathComponent("de-novo.m4a")
    var erase = TagChanges()
    erase.comment = ""
    erase.bpm = "128.4"
    try TagFile.write(erase, from: destination, to: again)
    var second = expected
    second.comment = ""
    second.bpm = "128"
    #expect(try TagFile.read(url: again) == second)
}

@Test func m4aStillDecodesTheSameAudio() throws {
    let folder = try Fixtures.folder()
    for lossless in [false, true] {
        let source = try Fixtures.m4a(in: folder, name: lossless ? "alac.m4a" : "aac.m4a", lossless: lossless)
        let destination = folder.appendingPathComponent(lossless ? "alac-saida.m4a" : "aac-saida.m4a")
        var changes = allFields().0
        changes.comment = String(repeating: "comentário comprido ", count: 500)
        changes.artwork = .set(Data(repeating: 7, count: 40_000))
        try TagFile.write(changes, from: source, to: destination)
        let original = try Fixtures.decoded(source)
        #expect(!original.isEmpty)
        #expect(try Fixtures.decoded(destination) == original)
    }
}

@Test func m4aWorksWithTheIndexBeforeOrAfterTheAudio() throws {
    let folder = try Fixtures.folder()
    let fixture = try Fixtures.m4a(in: folder)
    let original = try Fixtures.decoded(fixture)
    for toFront in [true, false] {
        let source = folder.appendingPathComponent(toFront ? "frente.m4a" : "fim.m4a")
        try relocatingMoov(fixture, toFront: toFront, to: source)
        let types = try order(source)
        let moov = try #require(types.firstIndex(of: "moov"))
        let mdat = try #require(types.firstIndex(of: "mdat"))
        #expect(toFront ? moov < mdat : moov > mdat)
        // O arquivo remontado pelo teste tem de tocar igual, senão o teste não prova nada.
        #expect(try Fixtures.decoded(source) == original)

        let destination = folder.appendingPathComponent(toFront ? "frente-saida.m4a" : "fim-saida.m4a")
        var changes = allFields().0
        changes.comment = String(repeating: "empurra o áudio para a frente ", count: 400)
        try TagFile.write(changes, from: source, to: destination)
        #expect(try order(destination) == types)
        #expect(try Fixtures.decoded(destination) == original)
        #expect(try TagFile.read(url: destination).title == "Título")

        // Encolher de volta também desloca as posições.
        let smaller = folder.appendingPathComponent(toFront ? "frente-menor.m4a" : "fim-menor.m4a")
        var erase = TagChanges()
        erase.comment = ""
        try TagFile.write(erase, from: destination, to: smaller)
        #expect(try Fixtures.decoded(smaller) == original)
    }
}

/// As caixas que envolvem a lista de tags, de fora para dentro. Vale para arquivo com o índice no fim.
private func tagParents(_ bytes: [UInt8]) throws -> [Box] {
    let moov = try #require(boxes(bytes, 0, bytes.count).first { $0.type == "moov" })
    let udta = try #require(boxes(bytes, moov.start + 8, moov.end).first { $0.type == "udta" })
    let meta = try #require(boxes(bytes, udta.start + 8, udta.end).first { $0.type == "meta" })
    let ilst = try #require(boxes(bytes, meta.start + 12, meta.end).first { $0.type == "ilst" })
    return [moov, udta, meta, ilst]
}

/// Um M4A já com tags e com o índice no fim: mexer no tamanho de uma tag não muda o áudio de lugar.
private func taggedWithIndexAtEnd(_ folder: URL, _ changes: TagChanges) throws -> [UInt8] {
    let tagged = folder.appendingPathComponent("com-tags.m4a")
    try TagFile.write(changes, from: try Fixtures.m4a(in: folder), to: tagged)
    let atEnd = folder.appendingPathComponent("indice-no-fim.m4a")
    try relocatingMoov(tagged, toFront: false, to: atEnd)
    return [UInt8](try Data(contentsOf: atEnd))
}

@Test func m4aKeepsUnknownAtoms() throws {
    let folder = try Fixtures.folder()
    var bytes = try taggedWithIndexAtEnd(folder, allFields().0)
    // Um átomo que o Clave não conhece, posto à mão no fim da lista de tags.
    let parents = try tagParents(bytes)
    let stranger = box("xyzw", box("data", [0, 0, 0, 1, 0, 0, 0, 0] + Array("fica aqui".utf8)))
    bytes.insert(contentsOf: stranger, at: parents[3].end)
    for parent in parents {
        bytes.replaceSubrange(parent.start..<parent.start + 4, with: be32(parent.end - parent.start + stranger.count))
    }
    let source = folder.appendingPathComponent("com-estranho.m4a")
    try Data(bytes).write(to: source)
    let original = try Fixtures.decoded(source)
    #expect(!original.isEmpty)

    let destination = folder.appendingPathComponent("saida.m4a")
    var changes = TagChanges()
    changes.title = "Outro"
    try TagFile.write(changes, from: source, to: destination)
    #expect(try Data(contentsOf: destination).range(of: Data(stranger)) != nil)
    #expect(try TagFile.read(url: destination).title == "Outro")
    #expect(try TagFile.read(url: destination).artist == "Artista")
    #expect(try Fixtures.decoded(destination) == original)
}

@Test func m4aNumericGenreIsReadAndReplaced() throws {
    let folder = try Fixtures.folder()
    var changes = TagChanges()
    changes.genre = "QUALQUER"
    var bytes = try taggedWithIndexAtEnd(folder, changes)
    // Troca o gênero em texto (caixa de 32 bytes) pelo gênero numerado: 36 = House, contado a partir de 1.
    let parents = try tagParents(bytes)
    let needle = be32(32) + [0xA9] + Array("gen".utf8)
    let at = try #require(Data(bytes).range(of: Data(needle))?.lowerBound)
    let numeric = box("gnre", box("data", [0, 0, 0, 0, 0, 0, 0, 0, 0, 36]))
    bytes.replaceSubrange(at..<at + 32, with: numeric)
    for parent in parents {
        bytes.replaceSubrange(parent.start..<parent.start + 4, with: be32(parent.end - parent.start + numeric.count - 32))
    }
    let source = folder.appendingPathComponent("numerado.m4a")
    try Data(bytes).write(to: source)
    #expect(try TagFile.read(url: source).genre == "House")

    let destination = folder.appendingPathComponent("saida.m4a")
    var replace = TagChanges()
    replace.genre = "Techno"
    try TagFile.write(replace, from: source, to: destination)
    #expect(try TagFile.read(url: destination).genre == "Techno")
    #expect(try Data(contentsOf: destination).range(of: Data("gnre".utf8)) == nil)
}

@Test func m4aUnicode() throws {
    let folder = try Fixtures.folder()
    let destination = folder.appendingPathComponent("saida.m4a")
    var changes = TagChanges()
    changes.title = "Coração"
    changes.artist = "Дискотека"
    changes.comment = "🔥 pista"
    try TagFile.write(changes, from: try Fixtures.m4a(in: folder), to: destination)
    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Coração")
    #expect(tags.artist == "Дискотека")
    #expect(tags.comment == "🔥 pista")
}

@Test func m4aCoverAndBackup() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.m4a(in: folder)
    let first = folder.appendingPathComponent("um.m4a")
    let second = folder.appendingPathComponent("dois.m4a")
    let third = folder.appendingPathComponent("tres.m4a")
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

    var restore = TagChanges()
    restore.artwork = .remove
    restore.backupArtwork = .remove
    restore.coverMark = ""
    try TagFile.write(restore, from: second, to: third)
    tags = try TagFile.read(url: third)
    #expect(tags.artwork == nil)
    #expect(tags.backupArtwork == nil)
    #expect(tags.coverMark == "")
    #expect(try Fixtures.decoded(third) == Fixtures.decoded(source))
}

@Test func m4aFragmentedOrBrokenIsRefused() throws {
    let folder = try Fixtures.folder()
    let whole = [UInt8](try Data(contentsOf: Fixtures.m4a(in: folder)))
    let fragmented = folder.appendingPathComponent("fragmentado.m4a")
    try Data(whole + box("moof", [0, 0, 0, 0])).write(to: fragmented)
    #expect(throws: TagError.self) {
        try TagFile.write(allFields().0, from: fragmented, to: folder.appendingPathComponent("a.m4a"))
    }
    let cut = folder.appendingPathComponent("cortado.m4a")
    try Data(whole.prefix(whole.count - 100)).write(to: cut)
    #expect(throws: TagError.self) { try TagFile.read(url: cut) }
}


@Test func m4aWhoseTagBoxesDoNotCloseIsRefused() throws {
    let folder = try Fixtures.folder()
    var bytes = try taggedWithIndexAtEnd(folder, allFields().0)
    let ilst = try tagParents(bytes)[3]
    // Um byte a menos no tamanho da lista de tags: as caixas deixam de fechar umas nas outras.
    bytes.replaceSubrange(ilst.start..<ilst.start + 4, with: be32(ilst.end - ilst.start - 1))
    let source = folder.appendingPathComponent("torto.m4a")
    try Data(bytes).write(to: source)
    let before = try Fixtures.sha(source)
    #expect(throws: TagError.self) { try TagFile.read(url: source) }
    var changes = TagChanges()
    changes.key = "8A"
    #expect(throws: TagError.self) {
        try TagFile.write(changes, from: source, to: folder.appendingPathComponent("saida.m4a"))
    }
    #expect(try Fixtures.sha(source) == before)
}

@Test func m4aWithAnAbsurdBoxSizeIsRefusedWithoutCrashing() throws {
    let folder = try Fixtures.folder()
    let whole = [UInt8](try Data(contentsOf: Fixtures.m4a(in: folder)))
    let huge: [UInt8] = [0, 0, 0, 1] + Array("free".utf8) + [0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
    let source = folder.appendingPathComponent("absurdo.m4a")
    try Data(whole + huge).write(to: source)
    #expect(throws: TagError.self) { try TagFile.read(url: source) }
}
