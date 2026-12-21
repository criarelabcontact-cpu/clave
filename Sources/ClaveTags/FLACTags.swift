import ClaveLanguage
import Foundation
import ImageIO

/// FLAC: depois da marca "fLaC" vêm blocos de informação e, depois deles, o áudio. As tags ficam no bloco
/// de comentários; as capas, em blocos de imagem. Os outros blocos e o áudio são copiados sem mudança.
enum FLACTags {
    static let padding = 2048
    private static let maxBlockSize = (1 << 24) - 1
    private static let streamInfoType: UInt8 = 0, paddingType: UInt8 = 1, commentType: UInt8 = 4, pictureType: UInt8 = 6

    struct Block {
        let type: UInt8
        /// Onde o cabeçalho do bloco (4 bytes) começa.
        let offset: Int
        let size: Int
    }

    struct Layout {
        /// Bytes antes de "fLaC" (uma tag ID3 colada na frente, fora do padrão).
        let prefix: Int
        let blocks: [Block]
        let audioStart: Int
    }

    static func layout(_ file: FileBytes) throws -> Layout {
        let prefix = ID3Tag.headerSize(in: try file.read(at: 0, count: 10)) ?? 0
        guard try file.read(at: prefix, count: 4) == Data("fLaC".utf8) else { throw TagError.malformed(L("não é FLAC")) }
        var blocks: [Block] = []
        var offset = prefix + 4
        while true {
            let head = [UInt8](try file.exactly(at: offset, count: 4))
            let type = head[0] & 0x7F
            let size = Int(head[1]) << 16 | Int(head[2]) << 8 | Int(head[3])
            guard type != 127, offset + 4 + size <= file.size else { throw TagError.malformed(L("bloco do FLAC cortado")) }
            blocks.append(Block(type: type, offset: offset, size: size))
            offset += 4 + size
            if head[0] & 0x80 != 0 { break }
        }
        guard blocks.first?.type == streamInfoType else { throw TagError.malformed(L("FLAC sem o bloco de formato")) }
        return Layout(prefix: prefix, blocks: blocks, audioStart: offset)
    }

    // MARK: - Ler

    static func read(_ file: FileBytes) throws -> TagData {
        let layout = try layout(file)
        var data = TagData()
        if let block = layout.blocks.first(where: { $0.type == commentType }) {
            let comments = try VorbisComments(try file.exactly(at: block.offset + 4, count: block.size))
            for field in TextField.allCases { field.set(comments.value(names(field)), in: &data) }
        }
        let pictures = try self.pictures(layout, file)
        if let cover = coverIndex(pictures) { data.artwork = pictures[cover].image }
        if let backup = backupIndex(pictures) { data.backupArtwork = pictures[backup].image }
        return data
    }

    /// O nome principal de cada campo vem primeiro; os outros são lidos se o principal faltar.
    private static func names(_ field: TextField) -> [String] {
        switch field {
        case .title: return ["TITLE"]
        case .artist: return ["ARTIST"]
        case .album: return ["ALBUM"]
        case .genre: return ["GENRE"]
        case .comment: return ["COMMENT", "DESCRIPTION"]
        case .grouping: return ["GROUPING"]
        case .label: return ["LABEL", "ORGANIZATION", "PUBLISHER"]
        case .key: return ["INITIALKEY", "KEY"]
        case .bpm: return ["BPM", "TEMPO"]
        case .coverMark: return [ClaveMarks.coverField]
        }
    }

    // MARK: - Imagens

    private struct Picture {
        let blockIndex: Int
        let type: Int
        let description: String
        let image: Data
    }

    private static func pictures(_ layout: Layout, _ file: FileBytes) throws -> [Picture] {
        var found: [Picture] = []
        for (index, block) in layout.blocks.enumerated() where block.type == pictureType {
            let bytes = [UInt8](try file.exactly(at: block.offset + 4, count: block.size))
            var position = 0
            func number() -> Int? {
                guard position + 4 <= bytes.count else { return nil }
                defer { position += 4 }
                return Bytes.be32(bytes, position)
            }
            func take(_ count: Int) -> [UInt8]? {
                guard count >= 0, position + count <= bytes.count else { return nil }
                defer { position += count }
                return Array(bytes[position..<position + count])
            }
            guard let type = number(), let mimeSize = number(), take(mimeSize) != nil,
                  let descriptionSize = number(), let description = take(descriptionSize),
                  take(16) != nil, let imageSize = number(), let image = take(imageSize) else { continue }
            found.append(Picture(blockIndex: index, type: type, description: String(decoding: description, as: UTF8.self), image: Data(image)))
        }
        return found
    }

    private static func backupIndex(_ pictures: [Picture]) -> Int? {
        pictures.firstIndex { $0.type == 0 && $0.description == ClaveMarks.backupDescription }
    }

    private static func coverIndex(_ pictures: [Picture]) -> Int? {
        let backup = backupIndex(pictures)
        let candidates = pictures.indices.filter { $0 != backup }
        return candidates.first { pictures[$0].type == 3 } ?? candidates.first
    }

    private static func pictureBlock(_ image: Data, type: Int, description: String) -> Data {
        var width = 0, height = 0
        if let source = CGImageSourceCreateWithData(image as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
            height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        let mime = Array(ImageKind.mimeType(of: image).utf8)
        let text = Array(description.utf8)
        var out = Bytes.be32(type) + Bytes.be32(mime.count) + mime + Bytes.be32(text.count) + text
        out += Bytes.be32(width) + Bytes.be32(height) + Bytes.be32(24) + Bytes.be32(0) + Bytes.be32(image.count)
        return Data(out) + image
    }

    // MARK: - Gravar

    private enum Body {
        case range(offset: Int, count: Int)
        case bytes(Data)

        var count: Int {
            switch self {
            case .range(_, let count): return count
            case .bytes(let data): return data.count
            }
        }
    }

    static func write(_ changes: TagChanges, source: FileBytes, destination: URL) throws {
        let layout = try layout(source)
        var comments = VorbisComments()
        if let block = layout.blocks.first(where: { $0.type == commentType }) {
            comments = try VorbisComments(try source.exactly(at: block.offset + 4, count: block.size))
        }
        for field in TextField.allCases {
            if let value = field.change(in: changes) { comments.set(names(field), value) }
        }

        let pictures = try self.pictures(layout, source)
        let coverBlock = coverIndex(pictures).map { pictures[$0].blockIndex }
        let backupBlock = backupIndex(pictures).map { pictures[$0].blockIndex }
        func picture(_ change: ArtworkChange, type: Int, description: String) -> Data? {
            if case .set(let image) = change { return pictureBlock(image, type: type, description: description) }
            return nil
        }
        let newCover = picture(changes.artwork, type: 3, description: "")
        let newBackup = picture(changes.backupArtwork, type: 0, description: ClaveMarks.backupDescription)

        var out: [(type: UInt8, body: Body)] = []
        var wroteComments = false, wroteCover = false, wroteBackup = false
        for (index, block) in layout.blocks.enumerated() {
            switch block.type {
            case paddingType:
                continue
            case commentType:
                if !wroteComments { out.append((commentType, .bytes(comments.serialized()))) }
                wroteComments = true
            case pictureType where index == coverBlock && changes.artwork != .keep:
                if let newCover { out.append((pictureType, .bytes(newCover))) }
                wroteCover = true
            case pictureType where index == backupBlock && changes.backupArtwork != .keep:
                if let newBackup { out.append((pictureType, .bytes(newBackup))) }
                wroteBackup = true
            default:
                out.append((block.type, .range(offset: block.offset + 4, count: block.size)))
            }
        }
        if !wroteComments { out.append((commentType, .bytes(comments.serialized()))) }
        if !wroteCover, let newCover { out.append((pictureType, .bytes(newCover))) }
        if !wroteBackup, let newBackup { out.append((pictureType, .bytes(newBackup))) }
        out.append((paddingType, .bytes(Data(count: padding))))
        guard out.allSatisfy({ $0.body.count <= maxBlockSize }) else { throw TagError.tooLarge }

        let builder = try FileBuilder(destination: destination)
        try builder.copy(from: source, offset: 0, count: layout.prefix)
        try builder.write(Data("fLaC".utf8))
        for (index, block) in out.enumerated() {
            let last: UInt8 = index == out.count - 1 ? 0x80 : 0
            let size = block.body.count
            try builder.write(Data([block.type | last, UInt8(size >> 16), UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)]))
            switch block.body {
            case .range(let offset, let count): try builder.copy(from: source, offset: offset, count: count)
            case .bytes(let data): try builder.write(data)
            }
        }
        try builder.copy(from: source, offset: layout.audioStart, count: source.size - layout.audioStart)
        try builder.close()
    }
}

/// O bloco de comentários do FLAC: o nome de quem codificou e uma lista de "NOME=valor".
struct VorbisComments {
    var vendor: [UInt8] = Array("Clave".utf8)
    /// Cada entrada como está no arquivo, para as que o Clave não altera voltarem iguais.
    var entries: [[UInt8]] = []

    init() {}

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        var position = 0
        func number() throws -> Int {
            guard position + 4 <= bytes.count else { throw TagError.malformed(L("comentários do FLAC cortados")) }
            defer { position += 4 }
            return Bytes.le32(bytes, position)
        }
        func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, position + count <= bytes.count else { throw TagError.malformed(L("comentários do FLAC cortados")) }
            defer { position += count }
            return Array(bytes[position..<position + count])
        }
        vendor = try take(try number())
        let count = try number()
        for _ in 0..<count { entries.append(try take(try number())) }
    }

    private static func name(of entry: [UInt8]) -> String? {
        guard let equals = entry.firstIndex(of: 0x3D) else { return nil }
        return String(decoding: entry[..<equals], as: UTF8.self).uppercased()
    }

    /// O primeiro valor não vazio, seguindo a ordem de preferência dos nomes.
    func value(_ names: [String]) -> String {
        for name in names {
            for entry in entries where Self.name(of: entry) == name {
                let value = String(decoding: entry[(name.utf8.count + 1)...], as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return ""
    }

    /// Troca o campo: saem todas as entradas com qualquer um dos nomes e entra uma com o nome principal.
    mutating func set(_ names: [String], _ value: String) {
        let index = entries.firstIndex { entry in Self.name(of: entry).map(names.contains) ?? false } ?? entries.count
        var position = index
        entries = entries.enumerated().filter { offset, entry in
            let matches = Self.name(of: entry).map(names.contains) ?? false
            if matches, offset < index { position -= 1 }
            return !matches
        }.map(\.element)
        guard !value.isEmpty, let name = names.first else { return }
        entries.insert(Array("\(name)=\(value)".utf8), at: min(position, entries.count))
    }

    func serialized() -> Data {
        var out = Bytes.le32(vendor.count) + vendor + Bytes.le32(entries.count)
        for entry in entries { out += Bytes.le32(entry.count) + entry }
        return Data(out)
    }
}
