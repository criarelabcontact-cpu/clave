import ClaveLanguage
import Foundation

/// Lê trechos de um arquivo sem carregar tudo na memória.
final class FileBytes {
    let url: URL
    let size: Int
    private let handle: FileHandle

    init(url: URL) throws {
        self.url = url
        handle = try FileHandle(forReadingFrom: url)
        size = Int(try handle.seekToEnd())
    }

    deinit {
        try? handle.close()
    }

    /// Devolve até `count` bytes a partir de `offset` (menos, se o arquivo acabar antes).
    func read(at offset: Int, count: Int) throws -> Data {
        guard offset >= 0, offset < size, count > 0 else { return Data() }
        try handle.seek(toOffset: UInt64(offset))
        return try handle.read(upToCount: count) ?? Data()
    }

    /// Exatamente `count` bytes; se o arquivo acabar antes, é erro.
    func exactly(at offset: Int, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        let data = try read(at: offset, count: count)
        guard data.count == count else { throw TagError.malformed(L("o arquivo acaba antes do esperado")) }
        return data
    }
}

/// Monta um arquivo novo com bytes soltos e trechos copiados de outro arquivo.
final class FileBuilder {
    private let handle: FileHandle
    private(set) var count = 0

    init(destination: URL) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        handle = try FileHandle(forWritingTo: destination)
    }

    func write(_ data: Data) throws {
        guard !data.isEmpty else { return }
        try handle.write(contentsOf: data)
        count += data.count
    }

    /// Copia um trecho de outro arquivo, em blocos de 1 MB.
    func copy(from source: FileBytes, offset: Int, count: Int) throws {
        var position = offset
        var remaining = count
        while remaining > 0 {
            let block = try source.exactly(at: position, count: min(remaining, 1 << 20))
            try write(block)
            position += block.count
            remaining -= block.count
        }
    }

    func close() throws {
        try handle.synchronize()
        try handle.close()
    }
}

enum Bytes {
    static func be32(_ bytes: [UInt8], _ offset: Int = 0) -> Int {
        Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
    }

    static func le32(_ bytes: [UInt8], _ offset: Int = 0) -> Int {
        Int(bytes[offset + 3]) << 24 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 1]) << 8 | Int(bytes[offset])
    }

    static func be32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    static func le32(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }
}
