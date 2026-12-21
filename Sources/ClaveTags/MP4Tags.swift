import ClaveLanguage
import Foundation

/// M4A (AAC ou Apple Lossless): o arquivo é feito de caixas dentro de caixas. As tags ficam em
/// `moov/udta/meta/ilst`. O áudio (`mdat`) é copiado sem mudança; como o índice guarda a posição de cada
/// pedaço de áudio no arquivo, essas posições são corrigidas quando o tamanho das tags muda.
enum MP4Tags {
    struct Atom {
        let type: String
        let offset: Int
        let headerSize: Int
        /// Tamanho total, com o cabeçalho.
        let size: Int

        var end: Int { offset + size }
    }

    // MARK: - Caixas

    private static func name(_ bytes: ArraySlice<UInt8>) -> String {
        String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    private static func be64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(bytes[offset + $1]) }
    }

    /// As caixas do nível de cima do arquivo.
    static func topLevel(_ file: FileBytes) throws -> [Atom] {
        var atoms: [Atom] = []
        var offset = 0
        while offset < file.size {
            let head = [UInt8](try file.read(at: offset, count: 16))
            guard head.count >= 8 else { throw TagError.malformed(L("sobram bytes no fim do M4A")) }
            var size = Bytes.be32(head)
            var headerSize = 8
            if size == 1 {
                guard head.count == 16, be64(head, 8) <= UInt64(Int.max) else { throw TagError.malformed(L("caixa do M4A cortada")) }
                size = Int(be64(head, 8))
                headerSize = 16
            } else if size == 0 {
                size = file.size - offset
            }
            guard size >= headerSize, size <= file.size - offset else { throw TagError.malformed(L("caixa do M4A maior que o arquivo")) }
            atoms.append(Atom(type: name(head[4..<8]), offset: offset, headerSize: headerSize, size: size))
            offset += size
        }
        return atoms
    }

    /// As caixas dentro de um trecho que já está na memória. Para na primeira que não fecha direito.
    private static func children(_ bytes: [UInt8], _ from: Int, _ to: Int) -> [Atom] {
        var atoms: [Atom] = []
        var offset = from
        while offset + 8 <= to {
            var size = Bytes.be32(bytes, offset)
            var headerSize = 8
            if size == 1 {
                guard offset + 16 <= to, be64(bytes, offset + 8) <= UInt64(Int.max) else { break }
                size = Int(be64(bytes, offset + 8))
                headerSize = 16
            }
            guard size >= headerSize, size <= to - offset else { break }
            atoms.append(Atom(type: name(bytes[(offset + 4)..<(offset + 8)]), offset: offset, headerSize: headerSize, size: size))
            offset += size
        }
        return atoms
    }

    private static func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        Bytes.be32(8 + body.count) + [UInt8](type.data(using: .isoLatin1) ?? Data("????".utf8)) + body
    }

    // MARK: - Onde ficam as tags

    private struct Path {
        var moovChildren: [Atom] = []
        var udta: Atom?
        var udtaChildren: [Atom] = []
        var meta: Atom?
        /// `true` no formato do iTunes, em que a caixa `meta` começa com 4 bytes de versão.
        var metaHasVersion = true
        var metaChildren: [Atom] = []
        var ilst: Atom?
    }

    private static func path(in moov: [UInt8], headerSize: Int) throws -> Path {
        var path = Path()
        path.moovChildren = children(moov, headerSize, moov.count)
        guard path.moovChildren.last?.end == moov.count else { throw TagError.malformed(L("índice do M4A fora do padrão")) }
        guard let udta = path.moovChildren.first(where: { $0.type == "udta" }) else { return path }
        path.udta = udta
        path.udtaChildren = children(moov, udta.offset + udta.headerSize, udta.end)
        try mustClose(path.udtaChildren, moov, from: udta.offset + udta.headerSize, to: udta.end)
        guard let meta = path.udtaChildren.first(where: { $0.type == "meta" }) else { return path }
        path.meta = meta
        let body = meta.offset + meta.headerSize
        // No formato do QuickTime a caixa `meta` não tem os 4 bytes de versão: o `hdlr` vem logo.
        path.metaHasVersion = !(body + 8 <= meta.end && name(moov[(body + 4)..<(body + 8)]) == "hdlr")
        path.metaChildren = children(moov, body + (path.metaHasVersion ? 4 : 0), meta.end)
        try mustClose(path.metaChildren, moov, from: body + (path.metaHasVersion ? 4 : 0), to: meta.end)
        if let handler = path.metaChildren.first(where: { $0.type == "hdlr" }) {
            let kind = handler.offset + handler.headerSize + 8
            guard kind + 4 <= handler.end, name(moov[kind..<kind + 4]) == "mdir" else {
                throw TagError.malformed(L("tags do M4A em formato que o Clave não grava"))
            }
        }
        path.ilst = path.metaChildren.first { $0.type == "ilst" }
        if let ilst = path.ilst {
            let start = ilst.offset + ilst.headerSize
            try mustClose(children(moov, start, ilst.end), moov, from: start, to: ilst.end)
        }
        return path
    }

    /// As caixas de dentro têm de ocupar a caixa de fora inteira (zeros de sobra no fim são tolerados).
    /// Se não fecham, alguma tag ficaria de fora da leitura e sumiria na regravação: o Clave não mexe.
    private static func mustClose(_ atoms: [Atom], _ bytes: [UInt8], from: Int, to: Int) throws {
        let end = atoms.last?.end ?? from
        guard end == to || bytes[end..<to].allSatisfy({ $0 == 0 }) else {
            throw TagError.malformed(L("as caixas de tags do M4A não fecham"))
        }
    }

    // MARK: - Itens da lista de tags

    private enum Key: Equatable {
        case atom(String)
        case free(mean: String, name: String)

        static func == (a: Key, b: Key) -> Bool {
            switch (a, b) {
            case (.atom(let x), .atom(let y)): return x == y
            case (.free(let m1, let n1), .free(let m2, let n2)): return m1 == m2 && n1.lowercased() == n2.lowercased()
            default: return false
            }
        }
    }

    private struct Item {
        let key: Key
        /// A caixa inteira, como está no arquivo.
        var bytes: [UInt8]
    }

    private static let appleMean = "com.apple.iTunes"
    private static let claveMean = "com.clave"
    private static let coverKey = Key.atom("covr")
    private static let backupKey = Key.free(mean: claveMean, name: "original-cover")

    /// O nome principal de cada campo vem primeiro; os outros são lidos se o principal faltar.
    private static func keys(_ field: TextField) -> [Key] {
        switch field {
        case .title: return [.atom("\u{A9}nam")]
        case .artist: return [.atom("\u{A9}ART")]
        case .album: return [.atom("\u{A9}alb")]
        case .genre: return [.atom("\u{A9}gen"), .atom("gnre")]
        case .comment: return [.atom("\u{A9}cmt")]
        case .grouping: return [.atom("\u{A9}grp")]
        case .label: return [.free(mean: appleMean, name: "LABEL")]
        case .key: return [.free(mean: appleMean, name: "initialkey"), .free(mean: appleMean, name: "KEY")]
        case .bpm: return [.atom("tmpo")]
        case .coverMark: return [.free(mean: claveMean, name: "cover")]
        }
    }

    private static func items(_ bytes: [UInt8], _ ilst: Atom?) -> [Item] {
        guard let ilst else { return [] }
        return children(bytes, ilst.offset + ilst.headerSize, ilst.end).map { atom in
            let raw = Array(bytes[atom.offset..<atom.end])
            guard atom.type == "----" else { return Item(key: .atom(atom.type), bytes: raw) }
            var mean = "", name = ""
            for child in children(raw, atom.headerSize, raw.count) {
                let body = child.offset + child.headerSize + 4
                guard body <= child.end else { continue }
                let text = String(decoding: raw[body..<child.end], as: UTF8.self)
                if child.type == "mean" { mean = text }
                if child.type == "name" { name = text }
            }
            return Item(key: .free(mean: mean, name: name), bytes: raw)
        }
    }

    /// O tipo e o valor da primeira caixa `data` do item.
    private static func value(of item: Item) -> (type: Int, bytes: [UInt8])? {
        guard let data = children(item.bytes, 8, item.bytes.count).first(where: { $0.type == "data" }) else { return nil }
        let body = data.offset + data.headerSize
        guard body + 8 <= data.end else { return nil }
        return (Bytes.be32(item.bytes, body) & 0x00FF_FFFF, Array(item.bytes[(body + 8)..<data.end]))
    }

    private static func text(of item: Item) -> String {
        guard let value = value(of: item) else { return "" }
        if item.key == .atom("gnre") {
            guard value.bytes.count >= 2 else { return "" }
            return ID3Genres.name((Int(value.bytes[0]) << 8 | Int(value.bytes[1])) - 1) ?? ""
        }
        if item.key == .atom("tmpo") {
            let number = value.bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            return number > 0 ? String(number) : ""
        }
        return String(decoding: value.bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func dataBox(type: Int, _ value: [UInt8]) -> [UInt8] {
        box("data", Bytes.be32(type) + [0, 0, 0, 0] + value)
    }

    private static func item(_ key: Key, type: Int, _ value: [UInt8]) -> Item {
        switch key {
        case .atom(let name):
            return Item(key: key, bytes: box(name, dataBox(type: type, value)))
        case .free(let mean, let name):
            let body = box("mean", [0, 0, 0, 0] + Array(mean.utf8)) + box("name", [0, 0, 0, 0] + Array(name.utf8)) + dataBox(type: type, value)
            return Item(key: key, bytes: box("----", body))
        }
    }

    private static func imageType(_ image: Data) -> Int {
        ImageKind.mimeType(of: image) == "image/png" ? 14 : 13
    }

    /// Tira os itens com qualquer uma das chaves e põe o novo (se houver) no lugar do primeiro.
    private static func replace(_ keys: [Key], with new: Item?, in items: inout [Item]) {
        var position = items.firstIndex { keys.contains($0.key) } ?? items.count
        let before = items.prefix(position).filter { keys.contains($0.key) }.count
        position -= before
        items.removeAll { keys.contains($0.key) }
        if let new { items.insert(new, at: min(position, items.count)) }
    }

    // MARK: - Ler

    private static func moov(_ file: FileBytes) throws -> (atom: Atom, bytes: [UInt8], top: [Atom]) {
        let top = try topLevel(file)
        guard let moov = top.first(where: { $0.type == "moov" }) else { throw TagError.malformed(L("M4A sem índice")) }
        return (moov, [UInt8](try file.exactly(at: moov.offset, count: moov.size)), top)
    }

    static func read(_ file: FileBytes) throws -> TagData {
        let moov = try moov(file)
        let items = items(moov.bytes, try path(in: moov.bytes, headerSize: moov.atom.headerSize).ilst)
        var data = TagData()
        for field in TextField.allCases {
            for key in keys(field) {
                guard let item = items.first(where: { $0.key == key }) else { continue }
                let text = text(of: item)
                if !text.isEmpty {
                    field.set(text, in: &data)
                    break
                }
            }
        }
        if let cover = items.first(where: { $0.key == coverKey }), let value = value(of: cover), !value.bytes.isEmpty {
            data.artwork = Data(value.bytes)
        }
        if let backup = items.first(where: { $0.key == backupKey }), let value = value(of: backup), !value.bytes.isEmpty {
            data.backupArtwork = Data(value.bytes)
        }
        return data
    }

    // MARK: - Gravar

    static func write(_ changes: TagChanges, source: FileBytes, destination: URL) throws {
        let moov = try moov(source)
        guard !moov.top.contains(where: { $0.type == "moof" }) else { throw TagError.malformed(L("M4A fragmentado")) }
        let path = try path(in: moov.bytes, headerSize: moov.atom.headerSize)
        var items = items(moov.bytes, path.ilst)

        for field in TextField.allCases {
            guard let value = field.change(in: changes) else { continue }
            let keys = keys(field)
            var new: Item?
            if field == .bpm {
                if let number = Double(value.replacingOccurrences(of: ",", with: ".")), number >= 1, number < 65_535 {
                    let rounded = Int(number.rounded())
                    new = item(keys[0], type: 21, [UInt8(rounded >> 8), UInt8(rounded & 0xFF)])
                }
            } else if !value.isEmpty {
                new = item(keys[0], type: 1, Array(value.utf8))
            }
            replace(keys, with: new, in: &items)
        }
        switch changes.artwork {
        case .keep:
            break
        case .remove:
            replace([coverKey], with: nil, in: &items)
        case .set(let image):
            // Uma caixa de capa pode trazer várias imagens; só a primeira é trocada.
            var extra: [UInt8] = []
            if let old = items.first(where: { $0.key == coverKey }) {
                for data in children(old.bytes, 8, old.bytes.count).filter({ $0.type == "data" }).dropFirst() {
                    extra += old.bytes[data.offset..<data.end]
                }
            }
            let cover = Item(key: coverKey, bytes: box("covr", dataBox(type: imageType(image), [UInt8](image)) + extra))
            replace([coverKey], with: cover, in: &items)
        }
        switch changes.backupArtwork {
        case .keep: break
        case .remove: replace([backupKey], with: nil, in: &items)
        case .set(let image): replace([backupKey], with: item(backupKey, type: imageType(image), [UInt8](image)), in: &items)
        }

        var newMoov = rebuild(moov.bytes, headerSize: moov.atom.headerSize, path: path, items: items)
        guard newMoov.count <= Int(UInt32.max) else { throw TagError.tooLarge }
        try shiftChunkOffsets(in: &newMoov, from: 8, to: newMoov.count, by: newMoov.count - moov.atom.size, after: moov.atom.offset)

        let builder = try FileBuilder(destination: destination)
        try builder.copy(from: source, offset: 0, count: moov.atom.offset)
        try builder.write(Data(newMoov))
        try builder.copy(from: source, offset: moov.atom.end, count: source.size - moov.atom.end)
        try builder.close()
    }

    /// Monta o `moov` novo: tudo igual, menos a lista de tags (e as caixas em volta dela, que mudam de tamanho).
    private static func rebuild(_ moov: [UInt8], headerSize: Int, path: Path, items: [Item]) -> [UInt8] {
        func raw(_ atom: Atom) -> [UInt8] { Array(moov[atom.offset..<atom.end]) }
        let ilst = box("ilst", items.flatMap(\.bytes))

        var metaBody: [UInt8] = []
        if let meta = path.meta {
            if path.metaHasVersion {
                let start = meta.offset + meta.headerSize
                metaBody += moov[start..<start + 4]
            }
            var placed = false
            for child in path.metaChildren {
                if child.type == "ilst" {
                    metaBody += ilst
                    placed = true
                } else if child.type != "free" {
                    metaBody += raw(child)
                }
            }
            if !placed { metaBody += ilst }
        } else {
            let handler: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0] + Array("mdirappl".utf8) + [0, 0, 0, 0, 0, 0, 0, 0, 0]
            metaBody = [0, 0, 0, 0] + box("hdlr", handler) + ilst
        }
        let meta = box("meta", metaBody)

        var udtaBody: [UInt8] = []
        var placedMeta = false
        for child in path.udtaChildren {
            if child.type == "meta", !placedMeta {
                udtaBody += meta
                placedMeta = true
            } else {
                udtaBody += raw(child)
            }
        }
        if !placedMeta { udtaBody += meta }
        let udta = box("udta", udtaBody)

        var body: [UInt8] = []
        var placedUdta = false
        for child in path.moovChildren {
            if child.type == "udta", !placedUdta {
                body += udta
                placedUdta = true
            } else {
                body += raw(child)
            }
        }
        if !placedUdta { body += udta }
        return box("moov", body)
    }

    /// Soma `delta` à posição de cada pedaço de áudio que fica depois do índice (`stco` e `co64`).
    private static func shiftChunkOffsets(in moov: inout [UInt8], from: Int, to: Int, by delta: Int, after boundary: Int) throws {
        guard delta != 0 else { return }
        for atom in children(moov, from, to) {
            let body = atom.offset + atom.headerSize
            switch atom.type {
            case "trak", "mdia", "minf", "stbl":
                try shiftChunkOffsets(in: &moov, from: body, to: atom.end, by: delta, after: boundary)
            case "stco", "co64":
                let width = atom.type == "stco" ? 4 : 8
                guard body + 8 <= atom.end else { throw TagError.malformed(L("tabela de posições cortada")) }
                let count = Bytes.be32(moov, body + 4)
                guard body + 8 + count * width <= atom.end else { throw TagError.malformed(L("tabela de posições cortada")) }
                for index in 0..<count {
                    let at = body + 8 + index * width
                    let old = width == 4 ? Bytes.be32(moov, at) : Int(be64(moov, at))
                    guard old >= boundary else { continue }
                    let new = old + delta
                    guard new >= 0, width == 8 || new <= Int(UInt32.max) else { throw TagError.tooLarge }
                    let bytes = width == 4 ? Bytes.be32(new) : (0..<8).map { UInt8((UInt64(new) >> UInt64(56 - 8 * $0)) & 0xFF) }
                    moov.replaceSubrange(at..<at + width, with: bytes)
                }
            default:
                continue
            }
        }
    }
}
