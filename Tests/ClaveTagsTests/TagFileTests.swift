import AVFoundation
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveTags

private func le32(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)] }
private func riffChunk(_ id: String, _ data: [UInt8]) -> [UInt8] {
    Array(id.utf8) + le32(data.count) + data + (data.count % 2 == 1 ? [0] : [])
}

private func sampleChanges() -> TagChanges {
    var changes = TagChanges()
    changes.title = "Título novo"
    changes.key = "8A"
    changes.bpm = "124"
    changes.comment = "8A - Energy 6"
    return changes
}

@Test func mp3WithoutTagGainsOne() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.mp3(in: folder)
    let destination = folder.appendingPathComponent("saida.mp3")
    #expect(try TagFile.read(url: source) == TagData())
    try TagFile.write(sampleChanges(), from: source, to: destination)
    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Título novo")
    #expect(tags.key == "8A")
    #expect(tags.bpm == "124")
    #expect(tags.comment == "8A - Energy 6")
    #expect(try Data(contentsOf: destination).starts(with: Array("ID3".utf8)))
}

@Test func mp3KeepsAudioBytesAfterTag() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.mp3(in: folder)
    let first = folder.appendingPathComponent("um.mp3")
    let second = folder.appendingPathComponent("dois.mp3")
    try TagFile.write(sampleChanges(), from: source, to: first)
    var again = TagChanges()
    again.comment = String(repeating: "comentário comprido ", count: 200)
    try TagFile.write(again, from: first, to: second)

    let audio = try Data(contentsOf: source)
    for url in [first, second] {
        let written = try Data(contentsOf: url)
        let tagSize = try #require(ID3Tag.headerSize(in: written))
        #expect(written.dropFirst(tagSize) == audio)
    }
    #expect(try TagFile.read(url: second).title == "Título novo")
    #expect(try Fixtures.decoded(second) == Fixtures.decoded(source))
}

@Test func mp3LosesItsTagWhenEverythingIsErased() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.mp3(in: folder)
    let tagged = folder.appendingPathComponent("um.mp3")
    let clean = folder.appendingPathComponent("dois.mp3")
    var one = TagChanges()
    one.key = "8A"
    try TagFile.write(one, from: source, to: tagged)
    one.key = ""
    try TagFile.write(one, from: tagged, to: clean)
    #expect(try Data(contentsOf: clean) == Data(contentsOf: source))
}

@Test func wavRoundTripKeepsDataChunk() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.wav(in: folder)
    let destination = folder.appendingPathComponent("saida.wav")
    try TagFile.write(sampleChanges(), from: source, to: destination)
    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Título novo")
    #expect(tags.key == "8A")
    #expect(try Fixtures.chunk("data", in: destination, bigEndian: false) == Fixtures.chunk("data", in: source, bigEndian: false))
    let bytes = [UInt8](try Data(contentsOf: destination))
    #expect(Array(bytes[4..<8]) == le32(bytes.count - 8))
    #expect(try Fixtures.decoded(destination) == Fixtures.decoded(source))
}

@Test func wavWithOddChunkAndOldTagInTheMiddle() throws {
    let folder = try Fixtures.folder()
    let priv: [UInt8] = [9, 8, 7, 6, 5]
    var old = ID3Tag()
    var title = TagChanges()
    title.title = "Velho"
    old.apply(title)
    old.frames.append(ID3Frame(id: "PRIV", data: Data(priv)))
    let format: [UInt8] = [1, 0, 1, 0] + le32(8000) + le32(8000) + [1, 0, 8, 0]
    let list: [UInt8] = [1, 2, 3, 4, 5]
    let audio = (0..<101).map { UInt8(128 + Int(40 * sin(Double($0) / 5))) }
    let body = Array("WAVE".utf8) + riffChunk("fmt ", format) + riffChunk("LIST", list)
        + riffChunk("id3 ", [UInt8](old.serialized(padding: 7))) + riffChunk("data", audio)
    let source = folder.appendingPathComponent("montado.wav")
    try Data(Array("RIFF".utf8) + le32(body.count) + body).write(to: source)
    #expect(try TagFile.read(url: source).title == "Velho")

    let destination = folder.appendingPathComponent("saida.wav")
    var changes = TagChanges()
    changes.title = "Novo"
    try TagFile.write(changes, from: source, to: destination)

    #expect(try TagFile.read(url: destination).title == "Novo")
    #expect(try Fixtures.chunk("LIST", in: destination, bigEndian: false) == Data(list))
    #expect(try Fixtures.chunk("data", in: destination, bigEndian: false) == Data(audio))
    #expect(try Fixtures.chunk("fmt ", in: destination, bigEndian: false) == Data(format))
    let bytes = [UInt8](try Data(contentsOf: destination))
    #expect(Array(bytes[4..<8]) == le32(bytes.count - 8))
    #expect(bytes.count % 2 == 0)
    // O pedaço de tags foi para o fim, há só um, e o quadro desconhecido continua lá.
    let text = String(decoding: bytes, as: UTF8.self)
    #expect(text.components(separatedBy: "id3 ").count == 2)
    let tagChunk = try #require(try Fixtures.chunk("id3 ", in: destination, bigEndian: false))
    let parsed = try #require(try ID3Tag.parse(tagChunk))
    #expect(parsed.tag.frames.first { $0.id == "PRIV" }?.data == Data(priv))
    #expect(bytes.suffix(tagChunk.count + (tagChunk.count & 1)).starts(with: [UInt8](tagChunk)))
}

@Test func aiffRoundTrip() throws {
    let folder = try Fixtures.folder()
    let source = try Fixtures.aiff(in: folder)
    let destination = folder.appendingPathComponent("saida.aiff")
    try TagFile.write(sampleChanges(), from: source, to: destination)
    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Título novo")
    #expect(tags.comment == "8A - Energy 6")
    #expect(try Fixtures.chunk("SSND", in: destination, bigEndian: true) == Fixtures.chunk("SSND", in: source, bigEndian: true))
    let bytes = [UInt8](try Data(contentsOf: destination))
    let size = Int(bytes[4]) << 24 | Int(bytes[5]) << 16 | Int(bytes[6]) << 8 | Int(bytes[7])
    #expect(size == bytes.count - 8)
    #expect(try Fixtures.decoded(destination) == Fixtures.decoded(source))
}

@Test func detectsFormatByContent() throws {
    let folder = try Fixtures.folder()
    #expect(try TagFormat.detect(url: Fixtures.mp3(in: folder)) == .mp3)
    #expect(try TagFormat.detect(url: Fixtures.wav(in: folder)) == .wav)
    #expect(try TagFormat.detect(url: Fixtures.aiff(in: folder)) == .aiff)
    #expect(try TagFormat.detect(url: Fixtures.flac(in: folder)) == .flac)
    #expect(try TagFormat.detect(url: Fixtures.m4a(in: folder)) == .mp4)
    let text = folder.appendingPathComponent("nota.txt")
    try Data("isto não é música".utf8).write(to: text)
    #expect(throws: TagError.unsupportedFormat) { try TagFormat.detect(url: text) }
}

@Test func refusesExtensionThatLies() throws {
    let folder = try Fixtures.folder()
    let liar = folder.appendingPathComponent("mentira.mp3")
    try FileManager.default.copyItem(at: Fixtures.m4a(in: folder), to: liar)
    let before = try Fixtures.sha(liar)
    let destination = folder.appendingPathComponent("saida.mp3")
    #expect(throws: TagError.mismatchedExtension) { try TagFormat.detect(url: liar) }
    #expect(throws: TagError.mismatchedExtension) { try TagFile.write(sampleChanges(), from: liar, to: destination) }
    #expect(try Fixtures.sha(liar) == before)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
}

@Test func refusesTruncatedWav() throws {
    let folder = try Fixtures.folder()
    let whole = try Data(contentsOf: Fixtures.wav(in: folder))
    let cut = folder.appendingPathComponent("cortado.wav")
    try whole.prefix(whole.count / 2).write(to: cut)
    #expect(throws: TagError.self) { try TagFile.read(url: cut) }
    #expect(throws: TagError.self) {
        try TagFile.write(sampleChanges(), from: cut, to: folder.appendingPathComponent("saida.wav"))
    }
}

@Test func sourceIsNeverModified() throws {
    let folder = try Fixtures.folder()
    for source in [try Fixtures.mp3(in: folder), try Fixtures.wav(in: folder), try Fixtures.aiff(in: folder)] {
        let before = try Fixtures.sha(source)
        let destination = folder.appendingPathComponent("copia." + source.pathExtension)
        try TagFile.write(sampleChanges(), from: source, to: destination)
        #expect(try Fixtures.sha(source) == before)
        #expect(throws: TagError.self) { try TagFile.write(sampleChanges(), from: source, to: source) }
        #expect(try Fixtures.sha(source) == before)
    }
}

@Test func wavWithBytesAfterTheLastChunkKeepsThem() throws {
    // Arquivos recuperados de disco trazem sobras depois do último pedaço. O tocador ignora essas sobras;
    // o Clave guarda todas como estão e põe as tags antes delas, onde os programas conseguem achar.
    let folder = try Fixtures.folder()
    let format: [UInt8] = [1, 0, 1, 0] + le32(8000) + le32(8000) + [1, 0, 8, 0]
    let audio = (0..<400).map { UInt8(128 + Int(40 * sin(Double($0) / 5))) }
    let leftovers: [UInt8] = [0xFF, 0x1B, 0, 0, 0xF8, 0xFF, 0xFF, 0x39, 0, 0, 0xE9]
    let body = Array("WAVE".utf8) + riffChunk("fmt ", format) + riffChunk("data", audio) + leftovers
    let source = folder.appendingPathComponent("com-sobra.wav")
    try Data(Array("RIFF".utf8) + le32(body.count) + body).write(to: source)
    #expect(try TagFile.read(url: source) == TagData())

    let destination = folder.appendingPathComponent("saida.wav")
    try TagFile.write(sampleChanges(), from: source, to: destination)
    let bytes = [UInt8](try Data(contentsOf: destination))
    #expect(bytes.suffix(leftovers.count) == leftovers[...])
    #expect(Array(bytes[4..<8]) == le32(bytes.count - 8))
    #expect(try TagFile.read(url: destination).key == "8A")
    #expect(try Fixtures.chunk("data", in: destination, bigEndian: false) == Data(audio))
    #expect(try AudioIdentity.payloadDigest(url: destination) == AudioIdentity.payloadDigest(url: source))
    #expect(try Fixtures.decoded(destination) == Fixtures.decoded(source))

    // Gravar de novo não duplica as tags nem perde a sobra; mexer na sobra muda a impressão digital.
    let again = folder.appendingPathComponent("de-novo.wav")
    var second = TagChanges()
    second.title = "Outro"
    try TagFile.write(second, from: destination, to: again)
    let rewritten = [UInt8](try Data(contentsOf: again))
    #expect(rewritten.suffix(leftovers.count) == leftovers[...])
    #expect(String(decoding: rewritten, as: UTF8.self).components(separatedBy: "id3 ").count == 2)
    var tampered = rewritten
    tampered[tampered.count - 1] ^= 1
    let changed = folder.appendingPathComponent("mexido.wav")
    try Data(tampered).write(to: changed)
    #expect(try AudioIdentity.payloadDigest(url: changed) != AudioIdentity.payloadDigest(url: again))
}

/// A tag antiga (ID3v1): 128 bytes no fim do MP3.
private func oldTag(title: String, artist: String, album: String, year: String, comment: String, track: UInt8, genre: UInt8) -> [UInt8] {
    func field(_ text: String, _ size: Int) -> [UInt8] {
        let bytes = Array(text.data(using: .isoLatin1)!.prefix(size))
        return bytes + [UInt8](repeating: 0, count: size - bytes.count)
    }
    return Array("TAG".utf8) + field(title, 30) + field(artist, 30) + field(album, 30) + field(year, 4)
        + field(comment, 28) + [0, track, genre]
}

@Test func mp3WithOnlyTheOldTagKeepsItsFields() throws {
    // Muitos programas param de olhar a tag antiga quando o arquivo ganha a nova. Por isso, ao criar a
    // tag nova, o Clave leva para ela o que estava na antiga.
    let folder = try Fixtures.folder()
    let audio = try Data(contentsOf: Fixtures.mp3(in: folder))
    let source = folder.appendingPathComponent("antigo.mp3")
    try (audio + Data(oldTag(title: "Canção antiga", artist: "Banda", album: "Disco", year: "1999", comment: "nota", track: 7, genre: 17)))
        .write(to: source)

    var expected = TagData()
    expected.title = "Canção antiga"
    expected.artist = "Banda"
    expected.album = "Disco"
    expected.genre = "Rock"
    expected.comment = "nota"
    #expect(try TagFile.read(url: source) == expected)

    let destination = folder.appendingPathComponent("saida.mp3")
    var changes = TagChanges()
    changes.key = "8A"
    try TagFile.write(changes, from: source, to: destination)
    expected.key = "8A"
    #expect(try TagFile.read(url: destination) == expected)
    let written = try Data(contentsOf: destination)
    let parsed = try #require(try ID3Tag.parse(written))
    #expect(Set(parsed.tag.frames.map(\.id)) == ["TIT2", "TPE1", "TALB", "TYER", "TRCK", "TCON", "COMM", "TKEY"])
    // O áudio e a tag antiga continuam no arquivo, byte a byte.
    let original = try Data(contentsOf: source)
    #expect(written.dropFirst(parsed.byteCount) == original)
    #expect(try AudioIdentity.payloadDigest(url: destination) == AudioIdentity.payloadDigest(url: source))
}

@Test func mp3WithBothTagsUsesOnlyTheNewOne() throws {
    let folder = try Fixtures.folder()
    let audio = try Data(contentsOf: Fixtures.mp3(in: folder))
    var id3 = ID3Tag()
    var title = TagChanges()
    title.title = "Nova"
    id3.apply(title)
    let source = folder.appendingPathComponent("duas.mp3")
    try (id3.serialized(padding: 8) + audio + Data(oldTag(title: "Antiga", artist: "Banda", album: "", year: "", comment: "", track: 0, genre: 255)))
        .write(to: source)
    #expect(try TagFile.read(url: source).title == "Nova")
    #expect(try TagFile.read(url: source).artist == "")

    let destination = folder.appendingPathComponent("saida.mp3")
    var changes = TagChanges()
    changes.key = "8A"
    try TagFile.write(changes, from: source, to: destination)
    #expect(try TagFile.read(url: destination).artist == "")
    #expect(try TagFile.read(url: destination).title == "Nova")
}

@Test func emptyOldTagAddsNothing() throws {
    let folder = try Fixtures.folder()
    let audio = try Data(contentsOf: Fixtures.mp3(in: folder))
    let source = folder.appendingPathComponent("vazia.mp3")
    try (audio + Data(oldTag(title: "", artist: "", album: "", year: "", comment: "", track: 0, genre: 255))).write(to: source)
    #expect(try TagFile.read(url: source) == TagData())
    let destination = folder.appendingPathComponent("saida.mp3")
    var changes = TagChanges()
    changes.key = "8A"
    try TagFile.write(changes, from: source, to: destination)
    let parsed = try #require(try ID3Tag.parse(try Data(contentsOf: destination)))
    #expect(parsed.tag.frames.map(\.id) == ["TKEY"])
}


// MARK: - Tags próprias do WAV e do AIFF

/// O título e o artista como o leitor da Apple (o mesmo que o Clave usa para importar) devolve.
private func appleTitleAndArtist(_ url: URL) async throws -> [String] {
    // Mesma pergunta que a importação do Clave faz: todas as tags do arquivo, filtradas pelo campo comum.
    let items = try await AVURLAsset(url: url).load(.metadata)
    var found: [String] = []
    for identifier in [AVMetadataIdentifier.commonIdentifierTitle, .commonIdentifierArtist] {
        var text = ""
        for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
            if let value = try? await item.load(.stringValue) {
                text = value
                break
            }
        }
        found.append(text)
    }
    return found
}

@Test func wavWithOnlyItsOwnTagsKeepsThemVisible() async throws {
    // WAV com título e artista só na lista INFO. Ao ganhar o pedaço ID3, os outros programas passam a
    // olhar só para ele; por isso o ID3 novo nasce com o que estava na lista INFO.
    let folder = try Fixtures.folder()
    func info(_ id: String, _ text: String) -> [UInt8] {
        let data = Array(text.utf8) + [0]
        return Array(id.utf8) + le32(data.count) + data + (data.count % 2 == 1 ? [0] : [])
    }
    let format: [UInt8] = [1, 0, 1, 0] + le32(8000) + le32(8000) + [1, 0, 8, 0]
    let audio = (0..<4000).map { UInt8(128 + Int(40 * sin(Double($0) / 5))) }
    let list = Array("INFO".utf8) + info("INAM", "Titulo INFO") + info("IART", "Artista INFO") + info("IPRD", "Disco INFO")
        + info("IGNR", "House") + info("ICMT", "nota antiga") + info("ICRD", "2019")
    let body = Array("WAVE".utf8) + riffChunk("fmt ", format) + riffChunk("LIST", list) + riffChunk("data", audio)
    let source = folder.appendingPathComponent("info.wav")
    try Data(Array("RIFF".utf8) + le32(body.count) + body).write(to: source)
    #expect(try await appleTitleAndArtist(source) == ["Titulo INFO", "Artista INFO"])

    var expected = TagData()
    expected.title = "Titulo INFO"
    expected.artist = "Artista INFO"
    expected.album = "Disco INFO"
    expected.genre = "House"
    expected.comment = "nota antiga"
    #expect(try TagFile.read(url: source) == expected)

    let destination = folder.appendingPathComponent("saida.wav")
    var changes = TagChanges()
    changes.key = "8A"
    try TagFile.write(changes, from: source, to: destination)
    expected.key = "8A"
    #expect(try TagFile.read(url: destination) == expected)
    #expect(try await appleTitleAndArtist(destination) == ["Titulo INFO", "Artista INFO"])
    #expect(try Fixtures.chunk("LIST", in: destination, bigEndian: false) == Data(list))
    #expect(try Fixtures.chunk("data", in: destination, bigEndian: false) == Data(audio))
}

@Test func aiffWithOnlyItsOwnTagsKeepsThemVisible() async throws {
    let folder = try Fixtures.folder()
    func chunk(_ id: String, _ text: String) -> [UInt8] {
        let data = Array(text.utf8)
        let size = [UInt8((data.count >> 24) & 0xFF), UInt8((data.count >> 16) & 0xFF), UInt8((data.count >> 8) & 0xFF), UInt8(data.count & 0xFF)]
        return Array(id.utf8) + size + data + (data.count % 2 == 1 ? [0] : [])
    }
    var bytes = [UInt8](try Data(contentsOf: Fixtures.aiff(in: folder)))
    bytes += chunk("NAME", "Titulo AIFF") + chunk("AUTH", "Artista AIFF") + chunk("ANNO", "nota antiga")
    let total = bytes.count - 8
    bytes.replaceSubrange(4..<8, with: [UInt8((total >> 24) & 0xFF), UInt8((total >> 16) & 0xFF), UInt8((total >> 8) & 0xFF), UInt8(total & 0xFF)])
    let source = folder.appendingPathComponent("nativo.aiff")
    try Data(bytes).write(to: source)
    #expect(try await appleTitleAndArtist(source) == ["Titulo AIFF", "Artista AIFF"])
    #expect(try TagFile.read(url: source).title == "Titulo AIFF")
    #expect(try TagFile.read(url: source).comment == "nota antiga")

    let destination = folder.appendingPathComponent("saida.aiff")
    var changes = TagChanges()
    changes.key = "8A"
    try TagFile.write(changes, from: source, to: destination)
    let tags = try TagFile.read(url: destination)
    #expect(tags.title == "Titulo AIFF")
    #expect(tags.artist == "Artista AIFF")
    #expect(tags.comment == "nota antiga")
    #expect(tags.key == "8A")
    #expect(try await appleTitleAndArtist(destination) == ["Titulo AIFF", "Artista AIFF"])
    #expect(try Fixtures.decoded(destination) == Fixtures.decoded(source))
}
