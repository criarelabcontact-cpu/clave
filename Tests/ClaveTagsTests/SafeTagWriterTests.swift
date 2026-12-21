import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveTags

private let cover = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9])

private func stamp() -> TagChanges {
    var changes = TagChanges()
    changes.title = "Título novo"
    changes.comment = "8A - Energy 6"
    changes.key = "8A"
    changes.bpm = "124"
    changes.artwork = .set(cover)
    return changes
}

private func leftovers(in folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".clave-") }
}

@Test func writesAllFiveFormatsWithIdenticalAudio() throws {
    let folder = try Fixtures.folder()
    for url in try Fixtures.allFormats(in: folder) {
        let before = folder.appendingPathComponent("antes." + url.pathExtension)
        try FileManager.default.copyItem(at: url, to: before)
        let decodedBefore = try AudioIdentity.decodedDigest(url: before)
        #expect(decodedBefore.frames > 0)

        let written = try SafeTagWriter.apply(stamp(), to: url)

        #expect(written.title == "Título novo")
        #expect(written.key == "8A")
        let after = try AudioIdentity.decodedDigest(url: url)
        #expect(after.frames == decodedBefore.frames)
        #expect(after.digest == decodedBefore.digest)
        #expect(try AudioIdentity.payloadDigest(url: url) == AudioIdentity.payloadDigest(url: before))
        #expect(try Fixtures.sha(url) != Fixtures.sha(before))
        let tags = try TagFile.read(url: url)
        #expect(tags.comment == "8A - Energy 6")
        #expect(tags.bpm == "124")
        #expect(tags.artwork == cover)
        try FileManager.default.removeItem(at: before)
    }
    #expect(try leftovers(in: folder).isEmpty)
}

@Test func brokenWriterLeavesOriginalUntouched() throws {
    let folder = try Fixtures.folder()
    // Um gravador com defeito: corta o fim da cópia, ou troca um byte no meio do áudio.
    let cutsTheEnd: SafeTagWriter.Writer = { changes, source, destination in
        try TagFile.write(changes, from: source, to: destination)
        let data = try Data(contentsOf: destination)
        try data.prefix(data.count - 1000).write(to: destination)
    }
    let flipsAByte: SafeTagWriter.Writer = { changes, source, destination in
        try TagFile.write(changes, from: source, to: destination)
        var data = try Data(contentsOf: destination)
        data[data.count - 700] ^= 0x55
        try data.write(to: destination)
    }
    for url in try Fixtures.allFormats(in: folder) {
        for writer in [cutsTheEnd, flipsAByte] {
            let before = try Fixtures.sha(url)
            #expect(throws: SafeWriteError.audioChanged) { try SafeTagWriter.apply(stamp(), to: url, writer: writer) }
            #expect(try Fixtures.sha(url) == before)
        }
    }
    #expect(try leftovers(in: folder).isEmpty)
}

@Test func writerThatDropsATagIsRejected() throws {
    let folder = try Fixtures.folder()
    let url = try Fixtures.mp3(in: folder)
    let before = try Fixtures.sha(url)
    let forgetsTheKey: SafeTagWriter.Writer = { changes, source, destination in
        var partial = changes
        partial.key = nil
        try TagFile.write(partial, from: source, to: destination)
    }
    #expect(throws: SafeWriteError.tagsNotConfirmed) { try SafeTagWriter.apply(stamp(), to: url, writer: forgetsTheKey) }
    #expect(try Fixtures.sha(url) == before)
    #expect(try leftovers(in: folder).isEmpty)
}

@Test func readOnlyFolderIsReportedAndNothingChanges() throws {
    let folder = try Fixtures.folder()
    let url = try Fixtures.wav(in: folder)
    let before = try Fixtures.sha(url)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
    #expect(throws: SafeWriteError.folderNotWritable) { try SafeTagWriter.apply(stamp(), to: url) }
    #expect(try Fixtures.sha(url) == before)
}

@Test func missingFileIsReported() throws {
    let folder = try Fixtures.folder()
    #expect(throws: SafeWriteError.fileMissing) {
        try SafeTagWriter.apply(stamp(), to: folder.appendingPathComponent("sumiu.mp3"))
    }
}

@Test func fileThatDoesNotDecodeIsNotTouched() throws {
    let folder = try Fixtures.folder()
    // Um WAV com a estrutura certa mas com o formato de áudio zerado: o sistema não consegue tocar.
    func chunk(_ id: String, _ data: [UInt8]) -> [UInt8] {
        Array(id.utf8) + [UInt8(data.count & 0xFF), UInt8(data.count >> 8), 0, 0] + data
    }
    let body = Array("WAVE".utf8) + chunk("fmt ", [UInt8](repeating: 0, count: 16)) + chunk("data", [UInt8](repeating: 3, count: 100))
    let url = folder.appendingPathComponent("mudo.wav")
    try Data(Array("RIFF".utf8) + [UInt8(body.count & 0xFF), UInt8(body.count >> 8), 0, 0] + body).write(to: url)
    let before = try Fixtures.sha(url)
    #expect(throws: SafeWriteError.cannotVerify) { try SafeTagWriter.apply(stamp(), to: url) }
    #expect(try Fixtures.sha(url) == before)
    #expect(try leftovers(in: folder).isEmpty)
}

@Test func wrongExtensionIsRefusedBeforeAnyCopy() throws {
    let folder = try Fixtures.folder()
    let liar = folder.appendingPathComponent("mentira.mp3")
    try FileManager.default.copyItem(at: Fixtures.m4a(in: folder), to: liar)
    let before = try Fixtures.sha(liar)
    #expect(throws: TagError.mismatchedExtension) { try SafeTagWriter.apply(stamp(), to: liar) }
    #expect(try Fixtures.sha(liar) == before)
    #expect(try leftovers(in: folder).isEmpty)
}

@Test func keepsCreationDate() throws {
    let folder = try Fixtures.folder()
    let url = try Fixtures.mp3(in: folder)
    let created = Date(timeIntervalSince1970: 1_500_000_000)
    try FileManager.default.setAttributes([.creationDate: created, .posixPermissions: 0o640], ofItemAtPath: url.path)
    try SafeTagWriter.apply(stamp(), to: url)
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let after = try #require(attributes[.creationDate] as? Date)
    #expect(abs(after.timeIntervalSince(created)) < 2)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640)
}

@Test func payloadDigestNoticesAnyChangeInTheAudio() throws {
    let folder = try Fixtures.folder()
    for url in try Fixtures.allFormats(in: folder) {
        let before = try AudioIdentity.payloadDigest(url: url)
        var data = try Data(contentsOf: url)
        data[data.count - 700] ^= 0x01
        try data.write(to: url)
        #expect(try AudioIdentity.payloadDigest(url: url) != before)
    }
}

@Test func roundedBpmCountsAsConfirmed() throws {
    // O M4A só guarda BPM inteiro; pedir 124.4 e reler 124 não é erro.
    let folder = try Fixtures.folder()
    var changes = TagChanges()
    changes.bpm = "124.4"
    #expect(try SafeTagWriter.apply(changes, to: Fixtures.m4a(in: folder)).bpm == "124")
}

@Test func messagesAreInPortuguese() {
    let errors: [Error] = [
        TagError.unsupportedFormat, TagError.mismatchedExtension, TagError.tooLarge, TagError.malformed("pedaço cortado"),
        SafeWriteError.fileMissing, SafeWriteError.folderNotWritable, SafeWriteError.noSpace, SafeWriteError.cannotVerify,
        SafeWriteError.audioChanged, SafeWriteError.tagsNotConfirmed,
    ]
    let messages = errors.map(tagUserMessage)
    #expect(Set(messages).count == errors.count)
    for message in messages {
        #expect(message.hasSuffix("."))
        #expect(!message.contains("Error"))
        #expect(!message.contains("SafeWriteError"))
    }
    #expect(tagUserMessage(for: SafeWriteError.audioChanged).contains("original não foi alterado"))
    #expect(tagUserMessage(for: TagError.malformed("pedaço cortado")).contains("pedaço cortado"))
    #expect(tagUserMessage(for: CocoaError(.fileNoSuchFile)).hasPrefix("Não consegui gravar"))
}


@Test func writerThatLosesAnotherTagIsRejected() throws {
    // Não basta o que foi pedido estar lá: o que não foi pedido tem de continuar como estava.
    let folder = try Fixtures.folder()
    let url = try Fixtures.flac(in: folder)
    var first = TagChanges()
    first.title = "Fica"
    first.artwork = .set(cover)
    try SafeTagWriter.apply(first, to: url)
    let before = try Fixtures.sha(url)
    let dropsTheTitle: SafeTagWriter.Writer = { changes, source, destination in
        var more = changes
        more.title = ""
        try TagFile.write(more, from: source, to: destination)
    }
    let dropsTheCover: SafeTagWriter.Writer = { changes, source, destination in
        var more = changes
        more.artwork = .remove
        try TagFile.write(more, from: source, to: destination)
    }
    var onlyKey = TagChanges()
    onlyKey.key = "8A"
    for writer in [dropsTheTitle, dropsTheCover] {
        #expect(throws: SafeWriteError.tagsNotConfirmed) { try SafeTagWriter.apply(onlyKey, to: url, writer: writer) }
        #expect(try Fixtures.sha(url) == before)
    }
    #expect(try leftovers(in: folder).isEmpty)
}

@Test func leftoverCopiesAreRemovedOnlyWhenTheyAreOurs() throws {
    // Se o app morrer no meio de uma gravação, sobra a cópia escondida. Na abertura seguinte ela é apagada,
    // mas só se tiver o nome que o Clave dá, o original estiver ao lado e ela não for de agora.
    let folder = try Fixtures.folder()
    let song = try Fixtures.wav(in: folder, name: "musica.wav")
    func make(_ name: String, age: TimeInterval) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }
    let ours = try make(".musica.clave-0123ABCD.wav", age: 600)
    let fresh = try make(".musica.clave-89ABCDEF.wav", age: 1)
    let orphan = try make(".outra.clave-0123ABCD.wav", age: 600)
    let lookalike = try make("musica.clave-0123ABCD.wav", age: 600)
    #expect(SafeTagWriter.removeLeftovers(in: folder) == 1)
    let files = FileManager.default
    #expect(!files.fileExists(atPath: ours.path))
    for kept in [fresh, orphan, lookalike, song] { #expect(files.fileExists(atPath: kept.path)) }
}
