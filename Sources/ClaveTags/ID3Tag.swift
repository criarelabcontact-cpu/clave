import ClaveLanguage
import Foundation

/// Um quadro da tag: quatro letras de identificação, as marcas e os dados crus.
struct ID3Frame: Equatable {
    var id: String
    var flags: UInt16 = 0
    var data: Data
}

/// A tag ID3v2, usada em MP3, WAV e AIFF. Quadros que o Clave não altera voltam byte a byte.
struct ID3Tag: Equatable {
    /// 3 (ID3v2.3) ou 4 (ID3v2.4). Tags v2.2 são lidas e passam a 3.
    var version: UInt8 = 3
    var frames: [ID3Frame] = []

    var isEmpty: Bool { frames.isEmpty }

    // MARK: - Leitura

    /// Tamanho total da tag (cabeçalho, corpo e rodapé) a partir dos primeiros 10 bytes. `nil` = não é uma tag.
    static func headerSize(in prefix: Data) -> Int? {
        let b = [UInt8](prefix.prefix(10))
        guard b.count == 10, b[0] == 0x49, b[1] == 0x44, b[2] == 0x33, b[3] != 0xFF, b[4] != 0xFF,
              b[6] < 0x80, b[7] < 0x80, b[8] < 0x80, b[9] < 0x80 else { return nil }
        let footer = (b[3] == 4 && b[5] & 0x10 != 0) ? 10 : 0
        return 10 + synchsafe(b, 6) + footer
    }

    /// Lê a tag que está no começo de `data`. `nil` = não há tag ali.
    static func parse(_ data: Data) throws -> (tag: ID3Tag, byteCount: Int)? {
        guard let total = headerSize(in: data) else { return nil }
        let bytes = [UInt8](data.prefix(total))
        guard bytes.count == total else { throw TagError.malformed(L("a tag ID3 diz ser maior que o arquivo")) }
        let major = bytes[3], flags = bytes[5]
        guard (2...4).contains(major) else { throw TagError.malformed(L("versão de ID3 desconhecida")) }
        if major == 2, flags & 0x40 != 0 { throw TagError.malformed(L("tag ID3v2.2 comprimida")) }
        let footer = (major == 4 && flags & 0x10 != 0) ? 10 : 0
        var body = Array(bytes[10..<(total - footer)])
        let tagUnsync = flags & 0x80 != 0
        if tagUnsync, major < 4 { body = removeUnsync(body) }

        var position = 0
        if major >= 3, flags & 0x40 != 0 {
            guard body.count >= 4 else { throw TagError.malformed(L("cabeçalho estendido cortado")) }
            position = major == 3 ? 4 + Int(be32(body, 0)) : synchsafe(body, 0)
            guard position <= body.count else { throw TagError.malformed(L("cabeçalho estendido cortado")) }
        }

        var tag = ID3Tag(version: major == 4 ? 4 : 3, frames: [])
        let idSize = major == 2 ? 3 : 4
        let headerSize = major == 2 ? 6 : 10
        while position + headerSize <= body.count {
            let idBytes = Array(body[position..<position + idSize])
            // Zero no lugar do nome: é o preenchimento do fim da tag. O que vier depois não é quadro.
            if idBytes[0] == 0 { break }
            // Nome que não é de quadro, no meio da tag: parar aqui jogaria fora os quadros seguintes
            // (capa, marcações de outros programas). O Clave prefere não mexer no arquivo.
            guard isFrameID(idBytes) else { throw TagError.malformed(L("quadro de tag com nome inválido")) }
            var size: Int
            var frameFlags: UInt16 = 0
            if major == 2 {
                size = Int(body[position + 3]) << 16 | Int(body[position + 4]) << 8 | Int(body[position + 5])
            } else {
                size = major == 4 ? synchsafe(body, position + 4) : Int(be32(body, position + 4))
                if major == 4 { size = plainSizeIfSynchsafeIsWrong(body, at: position, synchsafe: size) }
                frameFlags = UInt16(body[position + 8]) << 8 | UInt16(body[position + 9])
            }
            let start = position + headerSize
            guard size <= body.count - start else { throw TagError.malformed(L("quadro de tag maior que a tag")) }
            position = start + size
            guard size > 0 else { continue }
            var payload = Array(body[start..<start + size])
            if major == 4 {
                if frameFlags & 0x0002 != 0 {
                    payload = removeUnsync(payload)
                    frameFlags &= ~0x0002
                } else if tagUnsync, containsUnsyncPair(payload) {
                    // A tag diz que tudo foi dessincronizado, o quadro diz que não, e há um FF 00 dentro
                    // dele: não dá para saber se o zero é do dado (uma capa JPEG tem muitos) ou foi posto.
                    throw TagError.malformed(L("tag com marca de dessincronização incoerente"))
                }
            }
            let id = String(decoding: idBytes, as: UTF8.self)
            if major == 2 {
                guard let converted = convertV22(id: id, payload: payload) else {
                    throw TagError.malformed(L("tag antiga (ID3v2.2) com quadro que o Clave não sabe converter"))
                }
                tag.frames.append(converted)
            } else {
                tag.frames.append(ID3Frame(id: id, flags: frameFlags, data: Data(payload)))
            }
        }
        return (tag, total)
    }

    func tagData() -> TagData {
        var data = TagData()
        data.title = text("TIT2")
        data.artist = text("TPE1")
        data.album = text("TALB")
        data.genre = ID3Genres.resolve(text("TCON"))
        data.grouping = text("TIT1")
        data.label = text("TPUB")
        data.key = text("TKEY")
        data.bpm = text("TBPM")
        if let index = commentIndex(), let comment = Self.readComment(frames[index].data) { data.comment = comment.text }
        if let index = userTextIndex(ClaveMarks.coverField), let user = Self.readUserText(frames[index].data) {
            data.coverMark = user.value
        }
        if let index = coverIndex() { data.artwork = Self.readPicture(frames[index].data)?.image }
        if let index = backupIndex() { data.backupArtwork = Self.readPicture(frames[index].data)?.image }
        if let index = objectIndex(ClaveMarks.seratoMarkers2) { data.seratoMarkers2 = Self.readObject(frames[index].data)?.content }
        data.hasOldSeratoMarkers = objectIndex(ClaveMarks.seratoOldMarkers) != nil
        return data
    }

    // MARK: - Alteração

    mutating func apply(_ changes: TagChanges) {
        setText("TIT2", changes.title)
        setText("TPE1", changes.artist)
        setText("TALB", changes.album)
        setText("TCON", changes.genre)
        setText("TIT1", changes.grouping)
        setText("TPUB", changes.label)
        setText("TKEY", changes.key)
        setText("TBPM", changes.bpm)
        if let comment = changes.comment { setComment(comment) }
        if let mark = changes.coverMark { setUserText(ClaveMarks.coverField, mark) }
        setPicture(changes.artwork, at: coverIndex(), type: 3, description: "")
        setPicture(changes.backupArtwork, at: backupIndex(), type: 0, description: ClaveMarks.backupDescription)
        setObject(changes.seratoMarkers2, description: ClaveMarks.seratoMarkers2)
    }

    /// A tag pronta para gravar, com `padding` bytes de folga no fim.
    func serialized(padding: Int) -> Data {
        var body = Data()
        for frame in frames where !frame.data.isEmpty {
            body.append(contentsOf: Array(frame.id.utf8))
            body.append(contentsOf: version == 4 ? Self.synchsafeBytes(frame.data.count) : Self.be32Bytes(frame.data.count))
            body.append(UInt8(frame.flags >> 8))
            body.append(UInt8(frame.flags & 0xFF))
            body.append(frame.data)
        }
        body.append(Data(count: padding))
        var out = Data([0x49, 0x44, 0x33, version, 0, 0])
        out.append(contentsOf: Self.synchsafeBytes(body.count))
        out.append(body)
        return out
    }

    // MARK: - Campos de texto

    /// `true` quando os dados do quadro estão legíveis (sem compressão, cifra ou byte de grupo).
    private func isPlain(_ frame: ID3Frame) -> Bool {
        version == 4 ? frame.flags & 0x004D == 0 : frame.flags & 0x00E0 == 0
    }

    private func text(_ id: String) -> String {
        for frame in frames where frame.id == id && isPlain(frame) {
            guard let encoding = frame.data.first else { continue }
            let value = Self.decode(Array(frame.data.dropFirst()), encoding: encoding)
            if !value.isEmpty { return value }
        }
        return ""
    }

    private mutating func setText(_ id: String, _ value: String?) {
        guard let value else { return }
        let index = frames.firstIndex { $0.id == id } ?? frames.count
        frames.removeAll { $0.id == id }
        guard !value.isEmpty else { return }
        let encoded = Self.encode(value)
        frames.insert(ID3Frame(id: id, data: Data([encoded.encoding] + encoded.bytes)), at: min(index, frames.count))
    }

    // MARK: - Comentário (COMM)

    private static func readComment(_ data: Data) -> (language: [UInt8], description: String, text: String)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let parts = split(Array(bytes[4...]), encoding: bytes[0])
        return (Array(bytes[1..<4]), decode(parts.head, encoding: bytes[0]), decode(parts.rest, encoding: bytes[0]))
    }

    /// O comentário "de verdade" é o de descrição vazia; os do iTunes (iTunNORM…) têm descrição e ficam de fora.
    private func commentIndex() -> Int? {
        let readable = frames.indices.filter { frames[$0].id == "COMM" && isPlain(frames[$0]) }
        return readable.first { Self.readComment(frames[$0].data)?.description.isEmpty == true }
    }

    private mutating func setComment(_ value: String) {
        var language = Array("eng".utf8)
        var index = frames.count
        if let existing = commentIndex() {
            if let old = Self.readComment(frames[existing].data) { language = old.language }
            frames.remove(at: existing)
            index = existing
        }
        guard !value.isEmpty else { return }
        let encoded = Self.encode(value)
        let emptyDescription: [UInt8] = encoded.encoding == 1 ? [0xFF, 0xFE, 0, 0] : [0]
        frames.insert(ID3Frame(id: "COMM", data: Data([encoded.encoding] + language + emptyDescription + encoded.bytes)), at: index)
    }

    // MARK: - Texto do usuário (TXXX)

    private static func readUserText(_ data: Data) -> (description: String, value: String)? {
        let bytes = [UInt8](data)
        guard let encoding = bytes.first else { return nil }
        let parts = split(Array(bytes.dropFirst()), encoding: encoding)
        return (decode(parts.head, encoding: encoding), decode(parts.rest, encoding: encoding))
    }

    private func userTextIndex(_ description: String) -> Int? {
        frames.indices.first {
            frames[$0].id == "TXXX" && isPlain(frames[$0]) && Self.readUserText(frames[$0].data)?.description == description
        }
    }

    private mutating func setUserText(_ description: String, _ value: String) {
        var index = frames.count
        if let existing = userTextIndex(description) {
            frames.remove(at: existing)
            index = existing
        }
        guard !value.isEmpty else { return }
        let payload: [UInt8] = [0] + Array(description.utf8) + [0] + Array(value.utf8.filter { $0 < 0x80 })
        frames.insert(ID3Frame(id: "TXXX", data: Data(payload)), at: index)
    }

    // MARK: - Imagens (APIC)

    private static func readPicture(_ data: Data) -> (type: UInt8, description: String, image: Data)? {
        let bytes = [UInt8](data)
        guard bytes.count > 4 else { return nil }
        let encoding = bytes[0]
        guard let mimeEnd = bytes[1...].firstIndex(of: 0), mimeEnd + 1 < bytes.count else { return nil }
        let type = bytes[mimeEnd + 1]
        let parts = split(Array(bytes[(mimeEnd + 2)...]), encoding: encoding)
        guard !parts.rest.isEmpty else { return nil }
        return (type, decode(parts.head, encoding: encoding), Data(parts.rest))
    }

    private func pictures() -> [(index: Int, type: UInt8, description: String)] {
        frames.indices.compactMap { index in
            guard frames[index].id == "APIC", isPlain(frames[index]),
                  let picture = Self.readPicture(frames[index].data) else { return nil }
            return (index, picture.type, picture.description)
        }
    }

    private func backupIndex() -> Int? {
        pictures().first { $0.type == 0 && $0.description == ClaveMarks.backupDescription }?.index
    }

    /// A capa: a imagem marcada como "capa da frente"; sem ela, a primeira que não seja a cópia do Clave.
    private func coverIndex() -> Int? {
        let backup = backupIndex()
        let candidates = pictures().filter { $0.index != backup }
        return (candidates.first { $0.type == 3 } ?? candidates.first)?.index
    }

    private mutating func setPicture(_ change: ArtworkChange, at existing: Int?, type: UInt8, description: String) {
        switch change {
        case .keep:
            return
        case .remove:
            if let existing { frames.remove(at: existing) }
        case .set(let image):
            let payload: [UInt8] = [0] + Array(ImageKind.mimeType(of: image).utf8) + [0, type]
                + Array(description.utf8) + [0] + [UInt8](image)
            let frame = ID3Frame(id: "APIC", data: Data(payload))
            if let existing { frames[existing] = frame } else { frames.append(frame) }
        }
    }

    // MARK: - Objetos (GEOB), onde o Serato guarda as marcações

    private static func readObject(_ data: Data) -> (description: String, content: Data)? {
        let bytes = [UInt8](data)
        guard let encoding = bytes.first, let mimeEnd = bytes.dropFirst().firstIndex(of: 0) else { return nil }
        let fileName = split(Array(bytes[(mimeEnd + 1)...]), encoding: encoding)
        let description = split(fileName.rest, encoding: encoding)
        return (decode(description.head, encoding: encoding), Data(description.rest))
    }

    private func objectIndex(_ description: String) -> Int? {
        frames.indices.first {
            frames[$0].id == "GEOB" && isPlain(frames[$0]) && Self.readObject(frames[$0].data)?.description == description
        }
    }

    private mutating func setObject(_ change: ArtworkChange, description: String) {
        let existing = objectIndex(description)
        switch change {
        case .keep:
            return
        case .remove:
            if let existing { frames.remove(at: existing) }
        case .set(let content):
            let payload: [UInt8] = [0] + Array("application/octet-stream".utf8) + [0, 0] + Array(description.utf8) + [0] + [UInt8](content)
            let frame = ID3Frame(id: "GEOB", data: Data(payload))
            if let existing { frames[existing] = frame } else { frames.append(frame) }
        }
    }

    // MARK: - ID3v2.2

    private static let v22Names: [String: String] = [
        "BUF": "RBUF", "CNT": "PCNT", "COM": "COMM", "CRA": "AENC", "ETC": "ETCO", "EQU": "EQUA", "GEO": "GEOB",
        "IPL": "IPLS", "MCI": "MCDI", "MLL": "MLLT", "POP": "POPM", "REV": "RVRB", "RVA": "RVAD", "SLT": "SYLT",
        "STC": "SYTC", "TAL": "TALB", "TBP": "TBPM", "TCM": "TCOM", "TCO": "TCON", "TCR": "TCOP", "TDA": "TDAT",
        "TDY": "TDLY", "TEN": "TENC", "TFT": "TFLT", "TIM": "TIME", "TKE": "TKEY", "TLA": "TLAN", "TLE": "TLEN",
        "TMT": "TMED", "TOA": "TOPE", "TOF": "TOFN", "TOL": "TOLY", "TOR": "TORY", "TOT": "TOAL", "TP1": "TPE1",
        "TP2": "TPE2", "TP3": "TPE3", "TP4": "TPE4", "TPA": "TPOS", "TPB": "TPUB", "TRC": "TSRC", "TRD": "TRDA",
        "TRK": "TRCK", "TSI": "TSIZ", "TSS": "TSSE", "TT1": "TIT1", "TT2": "TIT2", "TT3": "TIT3", "TXT": "TEXT",
        "TXX": "TXXX", "TYE": "TYER", "UFI": "UFID", "ULT": "USLT", "WAF": "WOAF", "WAR": "WOAR", "WAS": "WOAS",
        "WCM": "WCOM", "WCP": "WCOP", "WPB": "WPUB", "WXX": "WXXX", "TCP": "TCMP", "TS2": "TSO2", "TSA": "TSOA",
        "TSC": "TSOC", "TSP": "TSOP", "TST": "TSOT",
    ]

    /// Passa um quadro da v2.2 (três letras) para a v2.3. Quadro sem equivalente fica de fora.
    private static func convertV22(id: String, payload: [UInt8]) -> ID3Frame? {
        if id == "PIC" {
            guard payload.count > 5 else { return nil }
            let format = String(decoding: payload[1..<4], as: UTF8.self).uppercased()
            let mime = format == "PNG" ? "image/png" : "image/jpeg"
            return ID3Frame(id: "APIC", data: Data([payload[0]] + Array(mime.utf8) + [0] + payload[4...]))
        }
        guard let name = v22Names[id] else { return nil }
        return ID3Frame(id: name, data: Data(payload))
    }

    // MARK: - Bytes

    /// Letras maiúsculas e algarismos. Também vale o nome de 3 letras completado com zero ou espaço, que
    /// versões antigas do iTunes gravavam em tags v2.3; esse quadro é guardado como veio.
    private static func isFrameID(_ bytes: [UInt8]) -> Bool {
        func valid(_ byte: UInt8) -> Bool { (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x30 && byte <= 0x39) }
        if bytes.allSatisfy(valid) { return true }
        return bytes.count == 4 && bytes[0..<3].allSatisfy(valid) && (bytes[3] == 0 || bytes[3] == 0x20)
    }

    private static func containsUnsyncPair(_ bytes: [UInt8]) -> Bool {
        guard bytes.count > 1 else { return false }
        for index in 0..<(bytes.count - 1) where bytes[index] == 0xFF && bytes[index + 1] == 0 { return true }
        return false
    }

    /// Alguns programas gravaram o tamanho do quadro da v2.4 sem o formato "synchsafe". Se o tamanho lido
    /// não leva a um próximo quadro válido e o tamanho "comum" leva, vale o comum.
    private static func plainSizeIfSynchsafeIsWrong(_ body: [UInt8], at position: Int, synchsafe size: Int) -> Int {
        let plain = Int(be32(body, position + 4))
        guard plain != size else { return size }
        func landsWell(_ candidate: Int) -> Bool {
            let next = position + 10 + candidate
            if next == body.count { return true }
            guard next + 4 <= body.count else { return false }
            let id = Array(body[next..<next + 4])
            return isFrameID(id) || id.allSatisfy { $0 == 0 }
        }
        let anyHighBit = body[(position + 4)..<(position + 8)].contains { $0 >= 0x80 }
        if anyHighBit { return plain }
        return !landsWell(size) && landsWell(plain) ? plain : size
    }

    private static func synchsafe(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset] & 0x7F) << 21 | Int(bytes[offset + 1] & 0x7F) << 14
            | Int(bytes[offset + 2] & 0x7F) << 7 | Int(bytes[offset + 3] & 0x7F)
    }

    private static func be32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }

    static func synchsafeBytes(_ value: Int) -> [UInt8] {
        [UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F), UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)]
    }

    static func be32Bytes(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    /// Desfaz a "dessincronização": tira o zero posto depois de cada 0xFF.
    private static func removeUnsync(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            out.append(bytes[index])
            if bytes[index] == 0xFF, index + 1 < bytes.count, bytes[index + 1] == 0 { index += 1 }
            index += 1
        }
        return out
    }

    // MARK: - Texto

    /// Separa o primeiro texto (até o terminador) do resto.
    private static func split(_ bytes: [UInt8], encoding: UInt8) -> (head: [UInt8], rest: [UInt8]) {
        if encoding == 1 || encoding == 2 {
            var index = 0
            while index + 1 < bytes.count {
                if bytes[index] == 0, bytes[index + 1] == 0 { return (Array(bytes[..<index]), Array(bytes[(index + 2)...])) }
                index += 2
            }
            return (bytes, [])
        }
        guard let end = bytes.firstIndex(of: 0) else { return (bytes, []) }
        return (Array(bytes[..<end]), Array(bytes[(end + 1)...]))
    }

    private static func decode(_ bytes: [UInt8], encoding: UInt8) -> String {
        var text: String
        switch encoding {
        case 1:
            if bytes.starts(with: [0xFE, 0xFF]) {
                text = String(data: Data(bytes.dropFirst(2)), encoding: .utf16BigEndian) ?? ""
            } else {
                let body = bytes.starts(with: [0xFF, 0xFE]) ? Array(bytes.dropFirst(2)) : bytes
                text = String(data: Data(body), encoding: .utf16LittleEndian) ?? ""
            }
        case 2:
            text = String(data: Data(bytes), encoding: .utf16BigEndian) ?? ""
        case 3:
            text = String(decoding: bytes, as: UTF8.self)
        default:
            text = String(data: Data(bytes), encoding: .isoLatin1) ?? ""
        }
        // Na v2.4 um campo pode trazer vários valores separados por zero; na v2.3 o separador é a barra.
        text = text.split(separator: "\0", omittingEmptySubsequences: true).joined(separator: "/")
        return text.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Latin-1 quando o texto cabe (mais compatível com aparelhos antigos); senão UTF-16 com marca de ordem.
    private static func encode(_ text: String) -> (encoding: UInt8, bytes: [UInt8]) {
        if let latin = text.data(using: .isoLatin1, allowLossyConversion: false) { return (0, [UInt8](latin)) }
        return (1, [0xFF, 0xFE] + [UInt8](text.data(using: .utf16LittleEndian) ?? Data()))
    }
}
