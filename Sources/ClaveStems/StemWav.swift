import Foundation

/// Grava uma parte da faixa num arquivo WAV: dois canais, 16 bits, 44,1 kHz.
public enum StemWav {
    public static let sampleRate = 44_100

    public enum Failure: Error, Equatable {
        /// Já existe um arquivo com esse nome: nada é trocado.
        case exists
        case writeFailed
    }

    /// O tamanho do arquivo, em bytes, para uma faixa de `frames` quadros.
    public static func byteCount(frames: Int) -> Int64 {
        44 + Int64(max(0, frames)) * 4
    }

    /// As amostras de uma parte, de `start` em diante, intercaladas (esquerda, direita) em `into`.
    /// A melodia é calculada aqui: a faixa menos a voz, o baixo e a bateria.
    public static func fill(
        _ kind: StemKind, stems: StemSet, left: UnsafePointer<Float>, right: UnsafePointer<Float>,
        start: Int, count: Int, into buffer: UnsafeMutablePointer<Int16>
    ) {
        if kind == .melody {
            let voice = [stems.plane(.voice, channel: 0), stems.plane(.voice, channel: 1)]
            let bass = [stems.plane(.bass, channel: 0), stems.plane(.bass, channel: 1)]
            let drums = [stems.plane(.drums, channel: 0), stems.plane(.drums, channel: 1)]
            for (channel, mix) in [left, right].enumerated() {
                for index in 0..<count {
                    let frame = start + index
                    let sample = mix[frame].isFinite ? max(-1, min(1, mix[frame])) : 0
                    let whole = Int((sample * StemSet.scale).rounded())
                    let rest = whole - Int(voice[channel][frame]) - Int(bass[channel][frame]) - Int(drums[channel][frame])
                    buffer[index * 2 + channel] = Int16(max(-32_767, min(32_767, rest)))
                }
            }
        } else {
            for channel in 0..<2 {
                let plane = stems.plane(kind, channel: channel)
                for index in 0..<count { buffer[index * 2 + channel] = plane[start + index] }
            }
        }
    }

    /// Grava a parte em `destination`, que não pode existir. `left` e `right` são a faixa inteira, com os
    /// mesmos quadros de `stems`.
    public static func write(
        _ kind: StemKind, stems: StemSet, left: UnsafePointer<Float>, right: UnsafePointer<Float>, to destination: URL
    ) throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: destination.path) else { throw Failure.exists }
        let frames = stems.frames
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".clave-stem-\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: header(frames: frames)),
              let handle = try? FileHandle(forWritingTo: temporary)
        else { throw Failure.writeFailed }
        do {
            try handle.seekToEnd()
            let block = 65_536
            let buffer = UnsafeMutablePointer<Int16>.allocate(capacity: block * 2)
            defer { buffer.deallocate() }
            var written = 0
            while written < frames {
                let count = min(block, frames - written)
                fill(kind, stems: stems, left: left, right: right, start: written, count: count, into: buffer)
                // O WAV guarda os números com o byte menor primeiro, como este Mac.
                try handle.write(contentsOf: Data(bytes: buffer, count: count * 4))
                written += count
            }
            try handle.close()
            // Mover não troca um arquivo que tenha aparecido no meio-tempo.
            try manager.moveItem(at: temporary, to: destination)
        } catch {
            try? handle.close()
            try? manager.removeItem(at: temporary)
            throw (error as? CocoaError)?.code == .fileWriteFileExists ? Failure.exists : Failure.writeFailed
        }
    }

    private static func header(frames: Int) -> Data {
        let dataBytes = UInt32(max(0, frames) * 4)
        var data = Data()
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8))
        append32(36 + dataBytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append32(16)
        append16(1)                                 // PCM
        append16(2)                                 // canais
        append32(UInt32(sampleRate))
        append32(UInt32(sampleRate * 4))            // bytes por segundo
        append16(4)                                 // bytes por quadro
        append16(16)                                // bits
        data.append(contentsOf: Array("data".utf8))
        append32(dataBytes)
        return data
    }
}
