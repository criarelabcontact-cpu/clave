import Foundation

/// O que está escrito dentro de um arquivo de música. Texto vazio = campo ausente.
public struct TagData: Equatable, Sendable {
    public var title = ""
    public var artist = ""
    public var album = ""
    public var genre = ""
    public var comment = ""
    public var grouping = ""
    public var label = ""
    public var key = ""
    public var bpm = ""
    /// Estilo da capa gerada pelo Clave. Vazio = a capa do arquivo não foi feita pelo Clave.
    public var coverMark = ""
    /// A capa principal, como está no arquivo (JPEG ou PNG).
    public var artwork: Data?
    /// A capa original, guardada pelo Clave quando ele troca a capa principal.
    public var backupArtwork: Data?
    /// O conteúdo do quadro "Serato Markers2" (cues e loops do Serato), como está no arquivo. Só em tags ID3.
    public var seratoMarkers2: Data?
    /// `true` quando o arquivo tem o quadro antigo "Serato Markers_", que o Serato prefere ao novo.
    public var hasOldSeratoMarkers = false

    public init() {}
}

public enum ArtworkChange: Equatable, Sendable {
    case keep
    case set(Data)
    case remove
}

/// O que mudar num arquivo. `nil` = não mexe no campo; texto vazio = apaga o campo.
public struct TagChanges: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var genre: String?
    public var comment: String?
    public var grouping: String?
    public var label: String?
    public var key: String?
    public var bpm: String?
    public var coverMark: String?
    public var artwork = ArtworkChange.keep
    public var backupArtwork = ArtworkChange.keep
    /// As marcações do Serato (quadro "Serato Markers2"). Só os formatos com tag ID3 gravam isto.
    public var seratoMarkers2 = ArtworkChange.keep

    public init() {}

    public var isEmpty: Bool { self == TagChanges() }
}

public enum TagError: Error, Equatable {
    /// O arquivo não é de um formato em que o Clave grava.
    case unsupportedFormat
    /// O arquivo foge do padrão do formato; o texto diz onde.
    case malformed(String)
    /// A tag ou a capa não cabe no formato.
    case tooLarge
    /// A extensão do arquivo não bate com o conteúdo.
    case mismatchedExtension
}

/// Os campos de texto, para percorrer todos do mesmo jeito em qualquer formato.
enum TextField: CaseIterable {
    case title, artist, album, genre, comment, grouping, label, key, bpm, coverMark

    func change(in changes: TagChanges) -> String? {
        switch self {
        case .title: return changes.title
        case .artist: return changes.artist
        case .album: return changes.album
        case .genre: return changes.genre
        case .comment: return changes.comment
        case .grouping: return changes.grouping
        case .label: return changes.label
        case .key: return changes.key
        case .bpm: return changes.bpm
        case .coverMark: return changes.coverMark
        }
    }

    func set(_ value: String, in data: inout TagData) {
        switch self {
        case .title: data.title = value
        case .artist: data.artist = value
        case .album: data.album = value
        case .genre: data.genre = value
        case .comment: data.comment = value
        case .grouping: data.grouping = value
        case .label: data.label = value
        case .key: data.key = value
        case .bpm: data.bpm = value
        case .coverMark: data.coverMark = value
        }
    }

    func value(in data: TagData) -> String {
        switch self {
        case .title: return data.title
        case .artist: return data.artist
        case .album: return data.album
        case .genre: return data.genre
        case .comment: return data.comment
        case .grouping: return data.grouping
        case .label: return data.label
        case .key: return data.key
        case .bpm: return data.bpm
        case .coverMark: return data.coverMark
        }
    }
}

/// Nomes fixos com que o Clave marca o que ele mesmo pôs no arquivo.
enum ClaveMarks {
    static let coverField = "CLAVE_COVER"
    static let backupDescription = "Clave original"
    static let seratoMarkers2 = "Serato Markers2"
    static let seratoOldMarkers = "Serato Markers_"
}

enum ImageKind {
    /// "image/png" para PNG; o resto é tratado como JPEG.
    static func mimeType(of data: Data) -> String {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
    }
}
