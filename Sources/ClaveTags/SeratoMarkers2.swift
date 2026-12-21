import ClaveLanguage
import Foundation

/// As marcações que o Serato guarda dentro do arquivo de música (quadro "Serato Markers2").
/// Feito a partir da descrição pública do formato; não foi conferido no Serato de verdade.
///
/// O conteúdo do quadro é `01 01` seguido de um texto em base64 (sem "=", com quebra de linha a cada 72
/// caracteres), completado com zeros até 470 bytes. Decodificado, o base64 dá `01 01` e uma lista de
/// entradas: nome terminado em zero, tamanho em 4 bytes e os dados. A lista termina com um zero.
public struct SeratoMarkers2: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var type: String
        public var data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    /// Um hot cue: o botão (0 a 7), a posição em milissegundos e o nome.
    public struct Cue: Equatable, Sendable {
        public var index: Int
        public var milliseconds: Int
        public var name: String

        public init(index: Int, milliseconds: Int, name: String) {
            self.index = index
            self.milliseconds = milliseconds
            self.name = name
        }
    }

    /// Todas as entradas, na ordem do arquivo. As que o Clave não conhece ficam guardadas como vieram.
    public var entries: [Entry] = []

    static let minimumFrameSize = 470
    static let lineLength = 72
    /// As cores que o Serato dá aos oito hot cues.
    static let colors: [[UInt8]] = [
        [0xCC, 0x00, 0x00], [0xCC, 0x88, 0x00], [0x00, 0x00, 0xCC], [0xCC, 0xCC, 0x00],
        [0x00, 0xCC, 0x00], [0xCC, 0x00, 0xCC], [0x00, 0xCC, 0xCC], [0x88, 0x00, 0xCC],
    ]

    public init() {}

    public init(frameData: Data) throws {
        let bytes = [UInt8](frameData)
        guard bytes.count >= 2, bytes[0] == 1, bytes[1] == 1 else {
            throw TagError.malformed(L("marcações do Serato com começo desconhecido"))
        }
        var text = String(decoding: bytes.dropFirst(2).filter { $0 != 0x0A && $0 != 0x0D && $0 != 0 }, as: UTF8.self)
        // Às vezes o Serato grava um caractere a mais; a descrição do formato manda completar com "A".
        if text.count % 4 == 1 { text += "A" }
        while text.count % 4 != 0 { text += "=" }
        guard let decoded = Data(base64Encoded: text) else {
            throw TagError.malformed(L("marcações do Serato que não consegui decodificar"))
        }
        let payload = [UInt8](decoded)
        guard payload.count >= 2, payload[0] == 1, payload[1] == 1 else {
            throw TagError.malformed(L("marcações do Serato com começo desconhecido"))
        }
        var offset = 2
        while offset < payload.count, payload[offset] != 0 {
            guard let end = payload[offset...].firstIndex(of: 0), end + 5 <= payload.count else {
                throw TagError.malformed(L("marcações do Serato cortadas"))
            }
            let length = Bytes.be32(payload, end + 1)
            let start = end + 5
            guard length <= payload.count - start else { throw TagError.malformed(L("marcações do Serato cortadas")) }
            entries.append(Entry(type: String(decoding: payload[offset..<end], as: UTF8.self), data: Data(payload[start..<start + length])))
            offset = start + length
        }
    }

    /// O conteúdo do quadro, pronto para gravar.
    public func frameData() -> Data {
        var payload: [UInt8] = [1, 1]
        for entry in entries {
            payload += Array(entry.type.utf8) + [0] + Bytes.be32(entry.data.count) + [UInt8](entry.data)
        }
        payload.append(0)
        let text = Array(Data(payload).base64EncodedString().replacingOccurrences(of: "=", with: "").utf8)
        var out: [UInt8] = [1, 1]
        for (index, byte) in text.enumerated() {
            if index > 0, index % Self.lineLength == 0 { out.append(0x0A) }
            out.append(byte)
        }
        if out.count < Self.minimumFrameSize { out += [UInt8](repeating: 0, count: Self.minimumFrameSize - out.count) }
        return Data(out)
    }

    public var cues: [Cue] {
        entries.compactMap { entry in
            guard entry.type == "CUE", entry.data.count >= 13 else { return nil }
            let bytes = [UInt8](entry.data)
            let name = bytes[12...].prefix { $0 != 0 }
            return Cue(index: Int(bytes[1]), milliseconds: Bytes.be32(bytes, 2), name: String(decoding: name, as: UTF8.self))
        }
    }

    /// Troca os hot cues. As outras entradas (cor da faixa, loops, trava de BPM e as desconhecidas) ficam.
    public mutating func replaceCues(_ cues: [Cue]) {
        if entries.isEmpty {
            entries = [Entry(type: "COLOR", data: Data([0, 0xFF, 0xFF, 0xFF])), Entry(type: "BPMLOCK", data: Data([0]))]
        }
        var position = entries.firstIndex { $0.type == "CUE" }
            ?? entries.firstIndex { $0.type == "COLOR" }.map { $0 + 1 } ?? 0
        position -= entries.prefix(position).filter { $0.type == "CUE" }.count
        entries.removeAll { $0.type == "CUE" }
        let made = cues.map { cue -> Entry in
            let color = Self.colors[max(0, cue.index) % Self.colors.count]
            let data: [UInt8] = [0, UInt8(max(0, min(255, cue.index)))] + Bytes.be32(max(0, cue.milliseconds))
                + [0] + color + [0, 0] + Array(cue.name.utf8) + [0]
            return Entry(type: "CUE", data: Data(data))
        }
        entries.insert(contentsOf: made, at: min(position, entries.count))
    }
}
