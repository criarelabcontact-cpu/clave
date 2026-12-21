import ClaveLanguage
import Foundation

/// Os formatos em que o Clave lê e grava tags.
public enum TagFormat: String, Sendable, CaseIterable {
    case mp3, wav, aiff, flac, mp4

    var extensions: Set<String> {
        switch self {
        case .mp3: return ["mp3"]
        case .wav: return ["wav", "wave"]
        case .aiff: return ["aif", "aiff", "aifc"]
        case .flac: return ["flac"]
        case .mp4: return ["m4a", "mp4", "m4b"]
        }
    }

    /// Descobre o formato pelo conteúdo. Se a extensão do arquivo disser outra coisa, recusa.
    public static func detect(url: URL) throws -> TagFormat {
        let file = try FileBytes(url: url)
        let head = [UInt8](try file.read(at: 0, count: 12))
        let ext = url.pathExtension.lowercased()
        func ascii(_ range: Range<Int>) -> String {
            head.count >= range.upperBound ? String(decoding: head[range], as: UTF8.self) : ""
        }

        var found: TagFormat?
        if ascii(0..<4) == "RIFF", ascii(8..<12) == "WAVE" {
            found = .wav
        } else if ascii(0..<4) == "FORM", ["AIFF", "AIFC"].contains(ascii(8..<12)) {
            found = .aiff
        } else if ascii(0..<4) == "fLaC" {
            found = .flac
        } else if ascii(4..<8) == "ftyp" {
            found = .mp4
        } else if ascii(0..<3) == "ID3" {
            // Uma tag ID3 no começo pode estar na frente de um MP3 ou, fora do padrão, de um FLAC.
            let tagSize = ID3Tag.headerSize(in: Data(head.prefix(10))) ?? 0
            let after = [UInt8](try file.read(at: tagSize, count: 4))
            found = after == Array("fLaC".utf8) ? .flac : .mp3
        } else if head.count >= 2, head[0] == 0xFF, head[1] & 0xE0 == 0xE0 {
            found = .mp3
        } else if ext == "mp3", try hasMpegSync(file) {
            // MP3 com lixo antes do primeiro quadro: vale a extensão.
            found = .mp3
        }
        guard let found else { throw TagError.unsupportedFormat }
        guard found.extensions.contains(ext) else { throw TagError.mismatchedExtension }
        return found
    }

    private static func hasMpegSync(_ file: FileBytes) throws -> Bool {
        let bytes = [UInt8](try file.read(at: 0, count: 64 * 1024))
        guard bytes.count > 1 else { return false }
        for index in 0..<(bytes.count - 1) where bytes[index] == 0xFF && bytes[index + 1] & 0xE0 == 0xE0 { return true }
        return false
    }
}

/// A porta de entrada das tags: ler de um arquivo e escrever uma cópia alterada.
public enum TagFile {
    public static func read(url: URL) throws -> TagData {
        let format = try TagFormat.detect(url: url)
        let file = try FileBytes(url: url)
        switch format {
        case .mp3: return try MP3Tags.read(file)
        case .wav, .aiff: return try ChunkTags.read(file)
        case .flac: return try FLACTags.read(file)
        case .mp4: return try MP4Tags.read(file)
        }
    }

    /// Escreve em `destination` uma cópia de `source` com as mudanças. Nunca altera `source`.
    public static func write(_ changes: TagChanges, from source: URL, to destination: URL) throws {
        guard source.resolvingSymlinksInPath().path != destination.resolvingSymlinksInPath().path else {
            throw TagError.malformed(L("a cópia não pode ser o próprio arquivo"))
        }
        let format = try TagFormat.detect(url: source)
        let file = try FileBytes(url: source)
        do {
            switch format {
            case .mp3: try MP3Tags.write(changes, source: file, destination: destination)
            case .wav, .aiff: try ChunkTags.write(changes, source: file, destination: destination)
            case .flac: try FLACTags.write(changes, source: file, destination: destination)
            case .mp4: try MP4Tags.write(changes, source: file, destination: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}
