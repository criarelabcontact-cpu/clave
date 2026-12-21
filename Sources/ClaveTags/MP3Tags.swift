import ClaveLanguage
import Foundation

/// MP3: a tag ID3v2 fica no começo do arquivo; todo o resto é o áudio e é copiado sem mudança.
enum MP3Tags {
    static let padding = 1024

    /// A tag do começo (se houver) e onde o áudio começa.
    static func leadingTag(_ file: FileBytes) throws -> (tag: ID3Tag?, audioStart: Int) {
        guard let total = ID3Tag.headerSize(in: try file.read(at: 0, count: 10)) else { return (nil, 0) }
        guard total <= file.size else { throw TagError.malformed(L("a tag ID3 diz ser maior que o arquivo")) }
        guard let parsed = try ID3Tag.parse(try file.exactly(at: 0, count: total)) else { return (nil, 0) }
        return (parsed.tag, parsed.byteCount)
    }

    /// A tag antiga (ID3v1, os últimos 128 bytes do arquivo) passada para o formato novo. `nil` = não há.
    /// Muitos programas deixam de olhar a tag antiga quando o arquivo tem a nova; por isso, quando o Clave
    /// cria a tag nova, ele começa por copiar para ela o que estava na antiga.
    static func oldTag(_ file: FileBytes) throws -> ID3Tag? {
        guard file.size >= 128 else { return nil }
        let bytes = [UInt8](try file.exactly(at: file.size - 128, count: 128))
        guard bytes.starts(with: Array("TAG".utf8)) else { return nil }
        func text(_ range: Range<Int>) -> String {
            let field = bytes[range].prefix { $0 != 0 }
            return (String(bytes: field, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Na versão 1.1 da tag antiga, os dois últimos bytes do comentário guardam o número da faixa.
        let hasTrack = bytes[125] == 0 && bytes[126] != 0
        var changes = TagChanges()
        changes.title = text(3..<33)
        changes.artist = text(33..<63)
        changes.album = text(63..<93)
        changes.comment = text(97..<(hasTrack ? 125 : 127))
        changes.genre = ID3Genres.name(Int(bytes[127])) ?? ""
        var tag = ID3Tag()
        tag.apply(changes)
        let year = text(93..<97)
        if year.count == 4, Int(year) != nil { tag.frames.append(ID3Frame(id: "TYER", data: Data([0] + Array(year.utf8)))) }
        if hasTrack { tag.frames.append(ID3Frame(id: "TRCK", data: Data([0] + Array(String(bytes[126]).utf8)))) }
        return tag
    }

    static func read(_ file: FileBytes) throws -> TagData {
        try (leadingTag(file).tag ?? oldTag(file))?.tagData() ?? TagData()
    }

    static func write(_ changes: TagChanges, source: FileBytes, destination: URL) throws {
        let existing = try leadingTag(source)
        var tag = try existing.tag ?? oldTag(source) ?? ID3Tag()
        tag.apply(changes)
        let builder = try FileBuilder(destination: destination)
        if !tag.isEmpty { try builder.write(tag.serialized(padding: padding)) }
        try builder.copy(from: source, offset: existing.audioStart, count: source.size - existing.audioStart)
        try builder.close()
    }
}
