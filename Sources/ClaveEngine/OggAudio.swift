import CStbVorbis
import Foundation

/// Leitura de Ogg Vorbis. O sistema não toca nem decodifica OGG, então o Clave decodifica o arquivo (com o
/// stb_vorbis, de domínio público) para um WAV temporário, e o resto do app trabalha sobre esse WAV.
public enum OggAudio {
    public static func isOgg(_ url: URL) -> Bool {
        ["ogg", "oga"].contains(url.pathExtension.lowercased())
    }

    /// Começo do nome dos WAV temporários feitos para este arquivo: leva uma marca do caminho de origem.
    static func temporaryPrefix(for url: URL) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in url.path.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return "clave-ogg-\(String(hash, radix: 16))-"
    }

    private static func wavHeader(frames: Int, channels: Int, rate: Int) -> Data {
        func le32(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)] }
        func le16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)] }
        let dataBytes = frames * channels * 2
        var out = Array("RIFF".utf8) + le32(36 + dataBytes) + Array("WAVEfmt ".utf8) + le32(16) + le16(1) + le16(channels)
        out += le32(rate) + le32(rate * channels * 2) + le16(channels * 2) + le16(16) + Array("data".utf8) + le32(dataBytes)
        return Data(out)
    }

    /// Decodifica o OGG para um WAV de 16 bits na pasta temporária do sistema. Quem chama apaga o arquivo.
    public static func temporaryWav(for url: URL) throws -> URL {
        guard let ogg = clave_ogg_open(url.path) else { throw AudioDecodeError.unreadable }
        defer { clave_ogg_close(ogg) }
        let channels = min(2, max(1, Int(clave_ogg_channels(ogg))))
        let rate = Int(clave_ogg_sample_rate(ogg))
        guard rate > 0 else { throw AudioDecodeError.unreadable }
        // Quantos quadros o arquivo diz ter. Se a decodificação parar bem antes disso, há um trecho estragado.
        let declared = Int(clave_ogg_total_frames(ogg))

        let name = temporaryPrefix(for: url) + UUID().uuidString.prefix(8) + ".wav"
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard FileManager.default.createFile(atPath: destination.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: destination) else { throw AudioDecodeError.unreadable }
        var frames = 0
        do {
            try handle.write(contentsOf: wavHeader(frames: 0, channels: channels, rate: rate))
            var buffer = [Int16](repeating: 0, count: 16_384 * channels)
            // Um WAV não passa de 4 GB; mais que isso de OGG decodificado fica de fora.
            let limit = (0xFFFF_0000 - 44) / (channels * 2)
            while frames < limit {
                let got = buffer.withUnsafeMutableBufferPointer { pointer in
                    Int(clave_ogg_read(ogg, Int32(channels), pointer.baseAddress, Int32(pointer.count)))
                }
                if got <= 0 { break }
                try buffer.withUnsafeBufferPointer { pointer in
                    try handle.write(contentsOf: Data(bytes: pointer.baseAddress!, count: got * channels * 2))
                }
                frames += got
            }
            guard frames > 0 else { throw AudioDecodeError.empty }
            // Analisar só o começo e mostrar como se fosse a música inteira seria enganar o dono.
            guard declared <= 0 || frames >= declared / 100 * 95 else { throw AudioDecodeError.corrupt }
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: wavHeader(frames: frames, channels: channels, rate: rate))
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: destination)
            throw (error as? AudioDecodeError) ?? AudioDecodeError.unreadable
        }
        return destination
    }

    /// Os comentários Vorbis do arquivo (título, artista…), com os nomes em maiúsculas.
    public static func comments(url: URL) -> [String: String] {
        guard let ogg = clave_ogg_open(url.path) else { return [:] }
        defer { clave_ogg_close(ogg) }
        var found: [String: String] = [:]
        for index in 0..<clave_ogg_comment_count(ogg) {
            guard let pointer = clave_ogg_comment(ogg, index) else { continue }
            let text = String(cString: pointer)
            guard let equals = text.firstIndex(of: "=") else { continue }
            let key = text[..<equals].uppercased()
            let value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if found[key] == nil, !value.isEmpty { found[key] = value }
        }
        return found
    }

    /// A duração em segundos; 0 se o arquivo não puder ser lido.
    public static func duration(url: URL) -> Double {
        guard let ogg = clave_ogg_open(url.path) else { return 0 }
        defer { clave_ogg_close(ogg) }
        let rate = Double(clave_ogg_sample_rate(ogg))
        return rate > 0 ? Double(clave_ogg_total_frames(ogg)) / rate : 0
    }

    /// Apaga WAV temporários antigos que tenham sobrado (app fechado com uma faixa OGG carregada).
    public static func removeStaleTemporaries(olderThan age: TimeInterval = 6 * 3600) {
        let folder = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("clave-ogg-") {
            let file = folder.appendingPathComponent(name)
            if let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
               Date().timeIntervalSince(modified) > age {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
