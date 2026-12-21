import Foundation

/// Um par de faixas que o dono guardou como ideia de mashup.
public struct Mashup: Identifiable, Equatable, Sendable {
    public let id: Int64
    /// A faixa do deck A (a âncora).
    public var trackA: Track
    /// A faixa do deck B (a parceira).
    public var trackB: Track
    /// De 0 (sem nota) a 5.
    public var rating: Int
    /// Semitons de transposição de cada faixa quando o par foi salvo.
    public var shiftA: Int
    public var shiftB: Int
    /// O BPM em que as duas tocavam juntas.
    public var masterBPM: Double?
    public var createdAt: Date
}

/// A lista "Mashups favoritos".
public final class MashupStore: @unchecked Sendable {
    let db: Database
    private let tracks: TrackStore

    public init(db: Database) {
        self.db = db
        tracks = TrackStore(db: db)
    }

    /// Guarda o par. Salvar de novo o mesmo par (mesma âncora, mesma parceira) atualiza as transposições
    /// e o BPM, e mantém a nota e a data.
    @discardableResult
    public func save(
        trackA: Int64, trackB: Int64, shiftA: Int, shiftB: Int, masterBPM: Double?, now: Date = .now
    ) throws -> Int64 {
        try db.transaction { connection in
            try connection.execute(
                """
                INSERT INTO mashup (track_a, track_b, shift_a, shift_b, master_bpm, created_at) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT (track_a, track_b) DO UPDATE SET
                    shift_a = excluded.shift_a, shift_b = excluded.shift_b, master_bpm = excluded.master_bpm
                """,
                [
                    .int(trackA), .int(trackB), .int(Int64(shiftA)), .int(Int64(shiftB)),
                    masterBPM.map { .double($0) } ?? .null, .double(now.timeIntervalSince1970),
                ])
            let row = try connection.query(
                "SELECT id FROM mashup WHERE track_a = ? AND track_b = ?", [.int(trackA), .int(trackB)]).first
            guard let id = row?.int("id") else { throw DatabaseError.sql("mashup não foi salvo") }
            return id
        }
    }

    /// Do mais novo para o mais antigo.
    public func all() throws -> [Mashup] {
        let rows = try db.run { connection in
            try connection.query("SELECT * FROM mashup ORDER BY created_at DESC, id DESC")
        }
        return try rows.compactMap { row in
            guard let id = row.int("id"),
                  let trackA = try row.int("track_a").flatMap({ try tracks.track(id: $0) }),
                  let trackB = try row.int("track_b").flatMap({ try tracks.track(id: $0) }) else { return nil }
            return Mashup(
                id: id, trackA: trackA, trackB: trackB,
                rating: Int(row.int("rating") ?? 0),
                shiftA: Int(row.int("shift_a") ?? 0), shiftB: Int(row.int("shift_b") ?? 0),
                masterBPM: row.double("master_bpm"),
                createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0))
        }
    }

    public func count() throws -> Int {
        try db.run { Int(try $0.query("SELECT COUNT(*) AS total FROM mashup").first?.int("total") ?? 0) }
    }

    public func setRating(_ rating: Int, for id: Int64) throws {
        try db.run {
            try $0.execute("UPDATE mashup SET rating = ? WHERE id = ?", [.int(Int64(max(0, min(5, rating)))), .int(id)])
        }
    }

    public func remove(ids: [Int64]) throws {
        try db.transaction { connection in
            for id in ids { try connection.execute("DELETE FROM mashup WHERE id = ?", [.int(id)]) }
        }
    }
}
