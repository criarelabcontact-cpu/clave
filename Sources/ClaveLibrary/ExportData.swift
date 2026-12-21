import Foundation

/// O que o dono escolheu para levar cues e playlists a outros programas de DJ.
public struct ExportSettings: Codable, Equatable, Sendable {
    public var rekordbox = RekordboxExportOptions()
    /// O XML que o dono exportou do rekordbox na última vez.
    public var rekordboxXMLPath = ""
    /// Serato e Traktor vêm desligados: foram feitos pelas descrições públicas dos formatos e não puderam
    /// ser conferidos nos programas de verdade.
    public var seratoEnabled = false
    public var traktorEnabled = false
    /// Quando o Clave gerou pela última vez o XML para o rekordbox (segundos desde 1970; 0 = nunca).
    public var lastRekordboxExport = 0.0

    public init() {}

    /// Campo que faltar no que está guardado fica com o valor padrão, para ajustes antigos continuarem valendo.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        rekordbox = try values.decodeIfPresent(RekordboxExportOptions.self, forKey: .rekordbox) ?? RekordboxExportOptions()
        rekordboxXMLPath = try values.decodeIfPresent(String.self, forKey: .rekordboxXMLPath) ?? ""
        seratoEnabled = try values.decodeIfPresent(Bool.self, forKey: .seratoEnabled) ?? false
        traktorEnabled = try values.decodeIfPresent(Bool.self, forKey: .traktorEnabled) ?? false
        lastRekordboxExport = try values.decodeIfPresent(Double.self, forKey: .lastRekordboxExport) ?? 0
    }
}

/// Junta, do banco do Clave, o que vai para os outros programas.
public enum ExportData {
    /// Todas as faixas da coleção, cada uma com os cues dela.
    public static func tracks(_ store: TrackStore) throws -> [ExportTrack] {
        try store.tracks(TrackFilter(), sort: .addedAt, ascending: true).map { track in
            ExportTrack(track: track, cues: track.cueCount > 0 ? try store.cues(for: track.id) : [])
        }
    }

    /// As pastas e playlists do Clave, com as faixas na ordem salva. O emoji vai na frente do nome.
    public static func playlists(_ playlists: PlaylistStore, _ tracks: TrackStore) throws -> [ExportPlaylist] {
        func convert(_ node: PlaylistNode) throws -> ExportPlaylist {
            let playlist = node.playlist
            var ids: [Int64] = []
            if !playlist.isFolder {
                var filter = TrackFilter()
                filter.list = .playlist(playlist.id)
                ids = try tracks.tracks(filter, sort: .playlistPosition, ascending: true).map(\.id)
            }
            return ExportPlaylist(
                name: playlist.emoji.isEmpty ? playlist.name : "\(playlist.emoji) \(playlist.name)",
                isFolder: playlist.isFolder, trackIDs: ids, children: try (node.children ?? []).map(convert))
        }
        return try playlists.tree().map(convert)
    }
}
