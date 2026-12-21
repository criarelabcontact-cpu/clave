import ClaveLanguage
import Foundation

/// WAV e AIFF são feitos de pedaços com nome e tamanho. As tags ficam num pedaço ID3; os outros
/// pedaços (formato, áudio, marcações) são copiados sem mudança.
enum ChunkTags {
    struct Chunk {
        let id: String
        /// Onde o cabeçalho do pedaço começa no arquivo.
        let offset: Int
        /// Quantos bytes de dados o pedaço tem (sem o cabeçalho e sem o byte de alinhamento).
        let size: Int

        var dataOffset: Int { offset + 8 }
        var isTag: Bool { id.lowercased() == "id3 " }
    }

    struct Layout {
        /// AIFF guarda os números de trás para a frente em relação ao WAV.
        let bigEndian: Bool
        let header: [UInt8]
        let chunks: [Chunk]
        /// Onde começam as sobras depois do último pedaço válido (igual ao tamanho do arquivo quando não há).
        /// Tocadores ignoram essas sobras; o Clave copia todas como estão.
        let trailingStart: Int
    }

    static func layout(_ file: FileBytes) throws -> Layout {
        let header = [UInt8](try file.exactly(at: 0, count: 12))
        let bigEndian: Bool
        switch String(decoding: header[0..<4], as: UTF8.self) {
        case "RIFF": bigEndian = false
        case "FORM": bigEndian = true
        default: throw TagError.malformed(L("não é WAV nem AIFF"))
        }
        guard file.size <= Int(UInt32.max) else { throw TagError.tooLarge }

        var chunks: [Chunk] = []
        var offset = 12
        while offset + 8 <= file.size {
            let head = [UInt8](try file.exactly(at: offset, count: 8))
            // Nome que não é texto: daqui em diante são sobras, não pedaços.
            guard head[0..<4].allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { break }
            let size = bigEndian ? Bytes.be32(head, 4) : Bytes.le32(head, 4)
            // Pedaço que diz ser maior que o arquivo: o arquivo está cortado, e aí o Clave não mexe.
            guard offset + 8 + size <= file.size else { throw TagError.malformed(L("pedaço maior que o arquivo")) }
            chunks.append(Chunk(id: String(decoding: head[0..<4], as: UTF8.self), offset: offset, size: size))
            offset += 8 + size + (size & 1)
        }
        guard !chunks.isEmpty else { throw TagError.malformed(L("arquivo sem nenhum pedaço")) }
        return Layout(bigEndian: bigEndian, header: header, chunks: chunks, trailingStart: min(offset, file.size))
    }

    private static func existingTag(_ layout: Layout, _ file: FileBytes) throws -> ID3Tag? {
        for chunk in layout.chunks where chunk.isTag {
            if let parsed = try ID3Tag.parse(try file.exactly(at: chunk.dataOffset, count: chunk.size)) { return parsed.tag }
        }
        return nil
    }

    /// As tags próprias do formato passadas para ID3: a lista INFO do WAV; NAME, AUTH, ANNO e "(c) " do AIFF.
    /// Muitos programas (o leitor da Apple entre eles) deixam de olhar essas tags quando o arquivo ganha um
    /// pedaço ID3. Por isso, quando o Clave cria o pedaço ID3, ele começa por copiar para lá o que estava nelas.
    static func nativeTag(_ layout: Layout, _ file: FileBytes) throws -> ID3Tag? {
        var changes = TagChanges()
        var extra: [ID3Frame] = []
        func text(_ bytes: [UInt8]) -> String {
            let body = Array(bytes.prefix { $0 != 0 })
            let value = String(bytes: body, encoding: .utf8)
                ?? String(bytes: body, encoding: layout.bigEndian ? .macOSRoman : .windowsCP1252) ?? ""
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func frame(_ id: String, _ value: String) {
            guard !value.isEmpty, value.data(using: .isoLatin1) != nil else { return }
            extra.append(ID3Frame(id: id, data: Data([0] + [UInt8](value.data(using: .isoLatin1)!))))
        }
        if layout.bigEndian {
            for chunk in layout.chunks where chunk.size > 0 && chunk.size <= 64 * 1024 {
                guard ["NAME", "AUTH", "ANNO", "(c) "].contains(chunk.id) else { continue }
                let value = text([UInt8](try file.exactly(at: chunk.dataOffset, count: chunk.size)))
                switch chunk.id {
                case "NAME": if changes.title == nil { changes.title = value }
                case "AUTH": if changes.artist == nil { changes.artist = value }
                case "ANNO": if changes.comment == nil { changes.comment = value }
                default: frame("TCOP", value)
                }
            }
        } else {
            for chunk in layout.chunks where chunk.id == "LIST" && chunk.size >= 4 && chunk.size <= 1 << 20 {
                let bytes = [UInt8](try file.exactly(at: chunk.dataOffset, count: chunk.size))
                guard bytes.starts(with: Array("INFO".utf8)) else { continue }
                var offset = 4
                while offset + 8 <= bytes.count {
                    let size = Bytes.le32(bytes, offset + 4)
                    guard size <= bytes.count - offset - 8 else { break }
                    let value = text(Array(bytes[(offset + 8)..<(offset + 8 + size)]))
                    switch String(decoding: bytes[offset..<offset + 4], as: UTF8.self) {
                    case "INAM": changes.title = value
                    case "IART": changes.artist = value
                    case "IPRD": changes.album = value
                    case "IGNR": changes.genre = value
                    case "ICMT": changes.comment = value
                    case "ICOP": frame("TCOP", value)
                    case "ICRD": if value.count >= 4, Int(value.prefix(4)) != nil { frame("TYER", String(value.prefix(4))) }
                    default: break
                    }
                    offset += 8 + size + (size & 1)
                }
            }
        }
        var tag = ID3Tag()
        tag.apply(changes)
        tag.frames += extra
        return tag.isEmpty ? nil : tag
    }

    static func read(_ file: FileBytes) throws -> TagData {
        let layout = try layout(file)
        return try (existingTag(layout, file) ?? nativeTag(layout, file))?.tagData() ?? TagData()
    }

    static func write(_ changes: TagChanges, source: FileBytes, destination: URL) throws {
        let layout = try layout(source)
        var tag = try existingTag(layout, source) ?? nativeTag(layout, source) ?? ID3Tag()
        tag.apply(changes)
        let tagBytes = tag.isEmpty ? Data() : tag.serialized(padding: 0)
        let tagID = layout.chunks.first { $0.isTag }?.id ?? (layout.bigEndian ? "ID3 " : "id3 ")
        let kept = layout.chunks.filter { !$0.isTag }

        let trailing = source.size - layout.trailingStart
        var total = 4 + trailing
        for chunk in kept { total += 8 + chunk.size + (chunk.size & 1) }
        if !tagBytes.isEmpty { total += 8 + tagBytes.count + (tagBytes.count & 1) }
        guard total <= Int(UInt32.max) else { throw TagError.tooLarge }
        func number(_ value: Int) -> [UInt8] { layout.bigEndian ? Bytes.be32(value) : Bytes.le32(value) }

        let builder = try FileBuilder(destination: destination)
        try builder.write(Data(layout.header[0..<4] + number(total) + layout.header[8..<12]))
        for chunk in kept {
            // Cabeçalho, dados e (se existir no arquivo) o byte de alinhamento, como estão.
            let padded = 8 + chunk.size + (chunk.size & 1)
            let available = min(padded, source.size - chunk.offset)
            try builder.copy(from: source, offset: chunk.offset, count: available)
            if available < padded { try builder.write(Data([0])) }
        }
        if !tagBytes.isEmpty {
            try builder.write(Data(Array(tagID.utf8) + number(tagBytes.count)))
            try builder.write(tagBytes)
            if tagBytes.count & 1 == 1 { try builder.write(Data([0])) }
        }
        // As sobras vão para o fim, depois das tags, para os programas acharem as tags antes de esbarrar nelas.
        try builder.copy(from: source, offset: layout.trailingStart, count: trailing)
        try builder.close()
    }
}
