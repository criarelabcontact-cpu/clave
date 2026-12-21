import Foundation
import Testing
@testable import ClaveTags

// Montagem de tags à mão, para os testes não dependerem do código que eles conferem.
private func synchsafe(_ n: Int) -> [UInt8] {
    [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
}
private func be32(_ n: Int) -> [UInt8] {
    [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
}
private func frame23(_ id: String, _ payload: [UInt8], flags: [UInt8] = [0, 0]) -> [UInt8] {
    Array(id.utf8) + be32(payload.count) + flags + payload
}
private func frame24(_ id: String, _ payload: [UInt8], flags: [UInt8] = [0, 0]) -> [UInt8] {
    Array(id.utf8) + synchsafe(payload.count) + flags + payload
}
private func frame22(_ id: String, _ payload: [UInt8]) -> [UInt8] {
    Array(id.utf8) + [UInt8(payload.count >> 16), UInt8((payload.count >> 8) & 0xFF), UInt8(payload.count & 0xFF)] + payload
}
private func tag(version: UInt8, flags: UInt8 = 0, _ body: [UInt8], padding: Int = 0) -> Data {
    Data([0x49, 0x44, 0x33, version, 0, flags] + synchsafe(body.count + padding) + body + [UInt8](repeating: 0, count: padding))
}
private func latin(_ text: String) -> [UInt8] { [0] + Array(text.data(using: .isoLatin1)!) }
private func utf16(_ text: String) -> [UInt8] { [1, 0xFF, 0xFE] + Array(text.data(using: .utf16LittleEndian)!) }
private func comment(language: String = "eng", description: String, _ text: String) -> [UInt8] {
    [0] + Array(language.utf8) + Array(description.utf8) + [0] + Array(text.data(using: .isoLatin1)!)
}
private let jpegA = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9])
private let pngB = Data([0x89, 0x50, 0x4E, 0x47, 9, 8, 7, 6])
private let jpegC = Data([0xFF, 0xD8, 0xFF, 0xE1, 5, 5, 5, 0xFF, 0xD9])

private func parsed(_ data: Data) throws -> ID3Tag {
    try #require(try ID3Tag.parse(data)).tag
}

@Test func parsesV23TextFramesAndComment() throws {
    let data = tag(version: 3, frame23("TIT2", latin("Canção"))
        + frame23("TPE1", utf16("Артист"))
        + frame23("COMM", comment(description: "iTunNORM", " 0000 0000"))
        + frame23("COMM", comment(language: "por", description: "", "meu comentário")), padding: 32)
    let result = try #require(try ID3Tag.parse(data))
    #expect(result.byteCount == data.count)
    let tags = result.tag.tagData()
    #expect(tags.title == "Canção")
    #expect(tags.artist == "Артист")
    #expect(tags.comment == "meu comentário")
}

@Test func parsesV24SynchsafeAndUnsynchronisedFrames() throws {
    let long = String(repeating: "á", count: 200)
    let data = tag(version: 4, frame24("TIT2", [3] + Array(long.utf8))
        + frame24("PRIV", [1, 0xFF, 0x00, 0xE0, 2], flags: [0, 0x02])
        + frame24("TKEY", latin("8A")))
    let id3 = try parsed(data)
    #expect(id3.version == 4)
    #expect(id3.tagData().title == long)
    #expect(id3.tagData().key == "8A")
    let priv = try #require(id3.frames.first { $0.id == "PRIV" })
    #expect(priv.data == Data([1, 0xFF, 0xE0, 2]))
    #expect(priv.flags & 0x0002 == 0)
}

@Test func toleratesPlainSizesInV24() throws {
    // Versões antigas do iTunes gravavam o tamanho do quadro sem o formato "synchsafe".
    let long = String(repeating: "x", count: 200)
    let data = tag(version: 4, frame23("TIT2", latin(long)) + frame23("TALB", latin("Disco")))
    let tags = try parsed(data).tagData()
    #expect(tags.title == long)
    #expect(tags.album == "Disco")
}

@Test func parsesV22AndConvertsFrameIDs() throws {
    let data = tag(version: 2, frame22("TT2", latin("Um")) + frame22("TP1", latin("Dois"))
        + frame22("COM", comment(description: "", "c"))
        + frame22("PIC", [0] + Array("JPG".utf8) + [3, 0] + [UInt8](jpegA)))
    let id3 = try parsed(data)
    #expect(id3.version == 3)
    #expect(id3.frames.map(\.id) == ["TIT2", "TPE1", "COMM", "APIC"])
    let tags = id3.tagData()
    #expect(tags.title == "Um")
    #expect(tags.artist == "Dois")
    #expect(tags.comment == "c")
    #expect(tags.artwork == jpegA)
}

@Test func tagLevelUnsynchronisationIsUndone() throws {
    // Na v2.3 a tag inteira pode vir com um zero enfiado depois de cada 0xFF "perigoso".
    let real = frame23("PRIV", [0xFF, 0xFB, 7]) + frame23("TIT2", latin("X"))
    var stored: [UInt8] = []
    for (index, byte) in real.enumerated() {
        stored.append(byte)
        if byte == 0xFF, index + 1 < real.count, real[index + 1] >= 0xE0 || real[index + 1] == 0 { stored.append(0) }
    }
    #expect(stored.count == real.count + 1)
    let id3 = try parsed(tag(version: 3, flags: 0x80, stored))
    #expect(id3.frames.first?.data == Data([0xFF, 0xFB, 7]))
    #expect(id3.tagData().title == "X")
}

@Test func skipsExtendedHeader() throws {
    let extended: [UInt8] = be32(6) + [0, 0, 0, 0, 0, 0]
    let data = tag(version: 3, flags: 0x40, extended + frame23("TIT2", latin("X")))
    #expect(try parsed(data).tagData().title == "X")
}

@Test func numericGenreBecomesName() throws {
    func genre(_ text: String, version: UInt8 = 3) throws -> String {
        let frame = version == 4 ? frame24("TCON", latin(text)) : frame23("TCON", latin(text))
        return try parsed(tag(version: version, frame)).tagData().genre
    }
    #expect(try genre("(17)") == "Rock")
    #expect(try genre("(17)Hard") == "Hard")
    #expect(try genre("35", version: 4) == "House")
    #expect(try genre("Tech House") == "Tech House")
    #expect(try genre("(999)") == "(999)")
}

@Test func applyChangesOnlyTouchesNamedFields() throws {
    let priv: [UInt8] = [1, 2, 3, 0xFF, 0xFE, 0]
    let other: [UInt8] = [0] + Array("OUTRO".utf8) + [0] + Array("valor".utf8)
    var id3 = try parsed(tag(version: 3, frame23("TIT2", latin("Velho")) + frame23("PRIV", priv)
        + frame23("TXXX", other) + frame23("TALB", latin("Disco"))))
    var changes = TagChanges()
    changes.title = "Novo"
    changes.key = "8A"
    id3.apply(changes)
    let bytes = id3.serialized(padding: 64)
    let result = try #require(try ID3Tag.parse(bytes))
    #expect(result.byteCount == bytes.count)
    #expect(result.tag.frames.first { $0.id == "PRIV" }?.data == Data(priv))
    #expect(result.tag.frames.first { $0.id == "TXXX" }?.data == Data(other))
    let tags = result.tag.tagData()
    #expect(tags.title == "Novo")
    #expect(tags.album == "Disco")
    #expect(tags.key == "8A")
    #expect(tags.coverMark == "")
}

@Test func emptyStringRemovesFrame() throws {
    var id3 = try parsed(tag(version: 3, frame23("TKEY", latin("5A"))
        + frame23("COMM", comment(description: "iTunNORM", "0000"))
        + frame23("COMM", comment(description: "", "apagar"))))
    var changes = TagChanges()
    changes.key = ""
    changes.comment = ""
    id3.apply(changes)
    #expect(id3.frames.map(\.id) == ["COMM"])
    #expect(id3.tagData().comment == "")
    #expect(id3.tagData().key == "")
}

@Test func commentKeepsItsLanguageWhenReplaced() throws {
    var id3 = try parsed(tag(version: 3, frame23("COMM", comment(language: "por", description: "", "antes"))))
    var changes = TagChanges()
    changes.comment = "6A - Energy 6"
    id3.apply(changes)
    let frame = try #require(id3.frames.first)
    #expect(Array(frame.data[frame.data.startIndex + 1..<frame.data.startIndex + 4]) == Array("por".utf8))
    #expect(id3.tagData().comment == "6A - Energy 6")
}

@Test func roundTripsAccentsCyrillicAndEmoji() throws {
    var id3 = ID3Tag()
    var changes = TagChanges()
    changes.title = "Coração"
    changes.artist = "Дискотека"
    changes.comment = "🔥 pista"
    changes.grouping = "Grupo"
    changes.label = "Selo"
    changes.bpm = "124.5"
    changes.genre = "Forró"
    changes.album = "Álbum"
    id3.apply(changes)
    let back = try parsed(id3.serialized(padding: 0)).tagData()
    #expect(back.title == "Coração")
    #expect(back.artist == "Дискотека")
    #expect(back.comment == "🔥 pista")
    #expect(back.grouping == "Grupo")
    #expect(back.label == "Selo")
    #expect(back.bpm == "124.5")
    #expect(back.genre == "Forró")
    #expect(back.album == "Álbum")
    // Texto que cabe em Latin-1 vai em Latin-1 (mais compatível); o resto, em UTF-16.
    #expect(id3.frames.first { $0.id == "TIT2" }?.data.first == 0)
    #expect(id3.frames.first { $0.id == "TPE1" }?.data.first == 1)
}

@Test func coverAndBackupAreSeparate() throws {
    var id3 = ID3Tag()
    var changes = TagChanges()
    changes.artwork = .set(jpegA)
    changes.backupArtwork = .set(pngB)
    changes.coverMark = "dark"
    id3.apply(changes)
    var tags = try parsed(id3.serialized(padding: 10)).tagData()
    #expect(tags.artwork == jpegA)
    #expect(tags.backupArtwork == pngB)
    #expect(tags.coverMark == "dark")

    var second = TagChanges()
    second.artwork = .set(jpegC)
    id3.apply(second)
    tags = id3.tagData()
    #expect(tags.artwork == jpegC)
    #expect(tags.backupArtwork == pngB)
    #expect(id3.frames.filter { $0.id == "APIC" }.count == 2)

    var third = TagChanges()
    third.backupArtwork = .remove
    third.coverMark = ""
    id3.apply(third)
    tags = id3.tagData()
    #expect(tags.artwork == jpegC)
    #expect(tags.backupArtwork == nil)
    #expect(tags.coverMark == "")
    #expect(id3.frames.map(\.id) == ["APIC"])
}

@Test func garbageIsNotATag() throws {
    #expect(try ID3Tag.parse(Data("RIFF1234WAVEfmt ".utf8)) == nil)
    #expect(try ID3Tag.parse(Data([0x49, 0x44])) == nil)
    #expect(ID3Tag.headerSize(in: Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 2, 1])) == 10 + 257)
    #expect(throws: TagError.self) {
        try ID3Tag.parse(Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 2, 1, 0, 0]))
    }
}

@Test func emptyTagIsEmpty() throws {
    var id3 = try parsed(tag(version: 3, frame23("TKEY", latin("5A"))))
    #expect(!id3.isEmpty)
    var changes = TagChanges()
    changes.key = ""
    id3.apply(changes)
    #expect(id3.isEmpty)
}


// MARK: - Tags fora do padrão: guardar o que dá, recusar o resto (nunca perder em silêncio)

@Test func oddButPlausibleFrameNameIsKept() throws {
    // iTunes antigo gravava nomes de 3 letras dentro de tags v2.3, completados com um zero.
    let odd: [UInt8] = Array("TCP".utf8) + [0] + be32(2) + [0, 0] + [0, 0x31]
    let data = tag(version: 3, frame23("TIT2", latin("Um")) + odd + frame23("TALB", latin("Disco")), padding: 20)
    var id3 = try parsed(data)
    #expect(id3.frames.count == 3)
    #expect(id3.tagData().album == "Disco")
    var changes = TagChanges()
    changes.key = "8A"
    id3.apply(changes)
    #expect(id3.serialized(padding: 0).range(of: Data(odd)) != nil)
}

@Test func invalidFrameNameIsRefusedInsteadOfDroppingTheRest() throws {
    let data = tag(version: 3, frame23("TIT2", latin("Um")) + frame23("Tfoo", latin("x")) + frame23("TALB", latin("Disco")))
    #expect(throws: TagError.self) { try ID3Tag.parse(data) }
}

@Test func frameBiggerThanTheTagIsRefused() throws {
    let data = tag(version: 3, frame23("TIT2", latin("Um")) + Array("TALB".utf8) + be32(5000) + [0, 0] + latin("Disco"))
    #expect(throws: TagError.self) { try ID3Tag.parse(data) }
}

@Test func paddingFollowedByGarbageIsFine() throws {
    let body = frame23("TIT2", latin("Um")) + [UInt8](repeating: 0, count: 16) + [0xDE, 0xAD, 0xBE, 0xEF, 1, 2, 3, 4, 5, 6, 7, 8]
    #expect(try parsed(tag(version: 3, body)).tagData().title == "Um")
}

@Test func v22FrameWithoutEquivalentIsRefused() throws {
    let data = tag(version: 2, frame22("TT2", latin("Um")) + frame22("XYZ", [1, 2, 3]))
    #expect(throws: TagError.self) { try ID3Tag.parse(data) }
}

@Test func v24UnsynchronisedTagWithUnmarkedFrameIsRefused() throws {
    // A marca vale para a tag inteira, mas o quadro não diz que foi mexido e tem a sequência FF 00:
    // não dá para saber se o zero é da imagem ou foi posto. Na dúvida, o Clave não mexe.
    let picture: [UInt8] = [0] + Array("image/jpeg".utf8) + [0, 3, 0, 0xFF, 0xD8, 0xFF, 0x00, 0x10, 0xFF, 0xD9]
    #expect(throws: TagError.self) { try ID3Tag.parse(tag(version: 4, flags: 0x80, frame24("APIC", picture))) }
    // Sem FF 00 dentro do quadro não há dúvida, e a tag é lida.
    #expect(try parsed(tag(version: 4, flags: 0x80, frame24("TIT2", latin("Um")))).tagData().title == "Um")
}
