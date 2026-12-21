import ClaveEngine
import Foundation

/// Em que ponto da análise a faixa está.
public enum TrackState: String, Sendable {
    case queued, analyzing, ready, failed
}

/// O que vem escrito dentro do arquivo de música.
public struct FileMetadata: Sendable, Equatable {
    public var title = ""
    public var artist = ""
    public var album = ""
    public var genre = ""
    public var comment = ""
    public var artwork: Data?

    public init() {}
}

/// Uma faixa da coleção, como aparece numa linha da tabela.
public struct Track: Identifiable, Equatable, Sendable {
    public let id: Int64
    public var path: String
    public var title: String
    public var artist: String
    public var album: String
    public var genre: String
    public var comment: String
    public var duration: Double
    public var format: String
    public var addedAt: Date
    public var state: TrackState
    public var errorMessage: String?
    public var bpm: Double?
    public var key: MusicalKey?
    public var energy: Int?
    /// De 0 (sem nota) a 5.
    public var rating: Int
    public var cueCount: Int
    public var needsImprovement: Bool
    /// Posição dentro da playlist, a partir de 1. Só vem preenchida ao listar uma playlist.
    public var playlistPosition: Int?
    /// Campos que o dono mudou à mão. Tom, BPM e energia marcados aqui não são trocados por uma nova análise.
    public var manualFields: Set<TrackField> = []
    /// `true` enquanto houver resultado ou edição que ainda não foi para dentro do arquivo.
    public var pendingWrite = false
    /// A volta de acordes que mais se repete na faixa. Vazia quando não há dado ou nada se repete.
    public var chordLoop: [Chord] = []
    /// De quantas em quantas batidas o acorde troca.
    public var chordBeats: Double?

    public var url: URL { URL(fileURLWithPath: path) }
}

/// Os campos de uma faixa que o dono pode editar.
public enum TrackField: String, CaseIterable, Sendable {
    case title, artist, album, genre, comment, key, bpm, energy

    /// Os campos que são só texto (os outros vêm da análise).
    public static let textFields: Set<TrackField> = [.title, .artist, .album, .genre, .comment]
}

/// Uma edição feita pelo dono. `nil` = não mexe no campo.
public struct TrackEdit: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var genre: String?
    public var comment: String?
    public var key: MusicalKey?
    public var bpm: Double?
    public var energy: Int?
    /// Tom, BPM ou energia que devem voltar ao valor achado pela análise.
    public var resetToDetected: Set<TrackField> = []

    public init() {}

    public var isEmpty: Bool { self == TrackEdit() }
}

/// As listas da barra lateral.
public enum LibraryList: Hashable, Sendable {
    case all, queue, recent, needsImprovement, pendingWrite
    /// Os mashups favoritos (pares de faixas; têm tela própria).
    case mashups
    /// As faixas que combinam com a faixa carregada, em tom e energia.
    case dynamic
    case playlist(Int64)
}

/// A faixa que serve de referência para a lista "Combinam com a faixa".
public struct DynamicReference: Equatable, Sendable {
    public var trackID: Int64
    public var key: MusicalKey
    public var energy: Int?

    /// Quanto a energia pode ficar acima ou abaixo da referência.
    public static let energySpan = 1

    public init(trackID: Int64, key: MusicalKey, energy: Int?) {
        self.trackID = trackID
        self.key = key
        self.energy = energy
    }
}

public enum TrackSort: String, Sendable, CaseIterable {
    case title, artist, key, energy, bpm, keyName, cueCount, genre, comment, rating, addedAt, playlistPosition
}

/// O que a tabela está mostrando: qual lista, a busca e os filtros.
public struct TrackFilter: Equatable, Sendable {
    public var list: LibraryList = .all
    /// Procura em título, artista, álbum, gênero e comentário, sem diferenciar maiúsculas nem acentos.
    public var search = ""
    /// Vazio = todos os tons.
    public var keys: Set<MusicalKey> = []
    public var bpmRange: ClosedRange<Double>?
    public var energies: Set<Int> = []
    public var genres: Set<String> = []
    /// A faixa de referência da lista dinâmica. Só é usada quando `list` é `.dynamic`.
    public var reference: DynamicReference?

    public init() {}

    /// `true` quando há algum filtro de tom, BPM, energia ou gênero ligado.
    public var hasActiveFilters: Bool {
        !keys.isEmpty || bpmRange != nil || !energies.isEmpty || !genres.isEmpty
    }
}

public struct LibraryCounts: Equatable, Sendable {
    public var all = 0
    public var queue = 0
    public var recent = 0
    public var needsImprovement = 0
    public var pendingWrite = 0

    public init() {}
}

public enum TrackStoreError: Error, Equatable {
    case tooManyCues
    case notAnalyzed
}
