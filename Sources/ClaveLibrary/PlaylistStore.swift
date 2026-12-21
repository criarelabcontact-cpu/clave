import Foundation

/// Uma playlist ou uma pasta de playlists.
public struct Playlist: Identifiable, Equatable, Sendable {
    public let id: Int64
    public var parentID: Int64?
    public var name: String
    public var emoji: String
    public var isFolder: Bool
    public var position: Int
    public var trackCount: Int
}

/// Um item da árvore da barra lateral.
public struct PlaylistNode: Identifiable, Equatable, Sendable {
    public var playlist: Playlist
    /// `nil` para playlist comum; lista (talvez vazia) para pasta.
    public var children: [PlaylistNode]?

    public var id: Int64 { playlist.id }
}

public enum PlaylistError: Error, Equatable {
    /// Só pastas podem ter coisas dentro.
    case parentIsNotFolder
    /// Uma pasta não pode ir para dentro dela mesma.
    case wouldCreateCycle
    case emptyName
    /// Faixas vão em playlists, não em pastas.
    case isFolder
}

/// Pastas e playlists aninhadas, e as faixas de cada playlist em ordem.
public final class PlaylistStore: @unchecked Sendable {
    let db: Database

    public init(db: Database) {
        self.db = db
    }

    @discardableResult
    public func create(name: String, emoji: String = "", parentID: Int64? = nil, isFolder: Bool = false) throws -> Playlist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PlaylistError.emptyName }
        return try db.transaction { connection in
            if let parentID { try Self.requireFolder(parentID, connection) }
            let position = try Self.nextPosition(in: parentID, connection)
            try connection.execute(
                "INSERT INTO playlist (parent_id, name, emoji, is_folder, position) VALUES (?, ?, ?, ?, ?)",
                [parentID.map { .int($0) } ?? .null, .text(trimmed), .text(emoji), .int(isFolder ? 1 : 0), .int(Int64(position))])
            return Playlist(
                id: connection.lastInsertRowID, parentID: parentID, name: trimmed, emoji: emoji,
                isFolder: isFolder, position: position, trackCount: 0)
        }
    }

    /// Todas as pastas e playlists, já montadas em árvore.
    public func tree() throws -> [PlaylistNode] {
        let all: [Playlist] = try db.run { connection in
            try connection.query(
                """
                SELECT p.id, p.parent_id, p.name, p.emoji, p.is_folder, p.position,
                       (SELECT COUNT(*) FROM playlist_track pt WHERE pt.playlist_id = p.id) AS track_count
                FROM playlist p
                ORDER BY p.position, p.id
                """
            ).map { row in
                Playlist(
                    id: row.int("id") ?? 0, parentID: row.int("parent_id"), name: row.text("name") ?? "",
                    emoji: row.text("emoji") ?? "", isFolder: row.bool("is_folder"),
                    position: Int(row.int("position") ?? 0), trackCount: Int(row.int("track_count") ?? 0))
            }
        }
        var byParent: [Int64?: [Playlist]] = [:]
        for playlist in all { byParent[playlist.parentID, default: []].append(playlist) }
        func nodes(under parent: Int64?) -> [PlaylistNode] {
            (byParent[parent] ?? []).map { playlist in
                PlaylistNode(playlist: playlist, children: playlist.isFolder ? nodes(under: playlist.id) : nil)
            }
        }
        return nodes(under: nil)
    }

    public func rename(id: Int64, name: String, emoji: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PlaylistError.emptyName }
        try db.run { connection in
            try connection.execute("UPDATE playlist SET name = ?, emoji = ? WHERE id = ?", [.text(trimmed), .text(emoji), .int(id)])
        }
    }

    /// Leva uma playlist ou pasta para dentro de outra pasta, ou para a raiz (`nil`).
    public func move(id: Int64, toParent newParent: Int64?) throws {
        try db.transaction { connection in
            if let newParent {
                try Self.requireFolder(newParent, connection)
                // Sobe a partir do destino: se passar pelo item movido, o destino está dentro dele.
                var cursor: Int64? = newParent
                while let current = cursor {
                    if current == id { throw PlaylistError.wouldCreateCycle }
                    cursor = try connection.query("SELECT parent_id FROM playlist WHERE id = ?", [.int(current)]).first?.int("parent_id")
                }
            }
            let position = try Self.nextPosition(in: newParent, connection)
            try connection.execute(
                "UPDATE playlist SET parent_id = ?, position = ? WHERE id = ?",
                [newParent.map { .int($0) } ?? .null, .int(Int64(position)), .int(id)])
        }
    }

    /// Apaga a playlist. Uma pasta leva junto tudo o que tem dentro. As faixas continuam na coleção.
    public func delete(id: Int64) throws {
        try db.run { try $0.execute("DELETE FROM playlist WHERE id = ?", [.int(id)]) }
    }

    /// Acrescenta as faixas ao fim, na ordem dada. As que já estão na playlist são ignoradas.
    public func add(trackIDs: [Int64], to playlistID: Int64) throws {
        try db.transaction { connection in
            let row = try connection.query("SELECT is_folder FROM playlist WHERE id = ?", [.int(playlistID)]).first
            guard let row, !row.bool("is_folder") else { throw PlaylistError.isFolder }
            var next = Int(try connection.query(
                "SELECT COALESCE(MAX(position), -1) + 1 AS next FROM playlist_track WHERE playlist_id = ?",
                [.int(playlistID)]).first?.int("next") ?? 0)
            for trackID in trackIDs {
                try connection.execute(
                    "INSERT OR IGNORE INTO playlist_track (playlist_id, track_id, position) VALUES (?, ?, ?)",
                    [.int(playlistID), .int(trackID), .int(Int64(next))])
                if connection.changes == 1 { next += 1 }
            }
        }
    }

    public func remove(trackIDs: [Int64], from playlistID: Int64) throws {
        try db.transaction { connection in
            for trackID in trackIDs {
                try connection.execute(
                    "DELETE FROM playlist_track WHERE playlist_id = ? AND track_id = ?", [.int(playlistID), .int(trackID)])
            }
            try Self.renumber(playlistID, connection)
        }
    }

    /// Muda uma faixa de lugar. `from` e `to` contam a partir de 0; `to` além do fim vale como o fim.
    public func moveTrack(in playlistID: Int64, from: Int, to: Int) throws {
        try db.transaction { connection in
            var ids = try Self.trackIDs(in: playlistID, connection)
            guard ids.indices.contains(from) else { return }
            let moved = ids.remove(at: from)
            ids.insert(moved, at: max(0, min(ids.count, to)))
            try Self.writeOrder(ids, playlistID, connection)
        }
    }

    // MARK: - Apoio

    private static func requireFolder(_ id: Int64, _ connection: Connection) throws {
        let row = try connection.query("SELECT is_folder FROM playlist WHERE id = ?", [.int(id)]).first
        guard let row, row.bool("is_folder") else { throw PlaylistError.parentIsNotFolder }
    }

    private static func nextPosition(in parent: Int64?, _ connection: Connection) throws -> Int {
        let rows = try parent.map {
            try connection.query("SELECT COALESCE(MAX(position), -1) + 1 AS next FROM playlist WHERE parent_id = ?", [.int($0)])
        } ?? connection.query("SELECT COALESCE(MAX(position), -1) + 1 AS next FROM playlist WHERE parent_id IS NULL")
        return Int(rows.first?.int("next") ?? 0)
    }

    private static func trackIDs(in playlistID: Int64, _ connection: Connection) throws -> [Int64] {
        try connection.query(
            "SELECT track_id FROM playlist_track WHERE playlist_id = ? ORDER BY position", [.int(playlistID)]
        ).compactMap { $0.int("track_id") }
    }

    private static func writeOrder(_ ids: [Int64], _ playlistID: Int64, _ connection: Connection) throws {
        for (position, trackID) in ids.enumerated() {
            try connection.execute(
                "UPDATE playlist_track SET position = ? WHERE playlist_id = ? AND track_id = ?",
                [.int(Int64(position)), .int(playlistID), .int(trackID)])
        }
    }

    /// Deixa as posições seguidas (0, 1, 2…) depois que alguma faixa saiu.
    static func renumber(_ playlistID: Int64, _ connection: Connection) throws {
        try writeOrder(try trackIDs(in: playlistID, connection), playlistID, connection)
    }
}
