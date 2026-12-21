import ClaveEngine
import ClaveTags
import Foundation

/// As faixas da coleção e o que foi analisado de cada uma.
public final class TrackStore: @unchecked Sendable {
    public static let recentDays = 30

    let db: Database

    public init(db: Database) {
        self.db = db
    }

    // MARK: - Adicionar e remover

    /// Devolve `nil` se o caminho já está na coleção.
    @discardableResult
    public func add(path: String, metadata: FileMetadata, duration: Double, now: Date = .now) throws -> Track? {
        let url = URL(fileURLWithPath: path)
        let title = metadata.title.isEmpty ? url.deletingPathExtension().lastPathComponent : metadata.title
        let id: Int64? = try db.run { connection in
            try connection.execute(
                """
                INSERT OR IGNORE INTO track
                    (path, title, artist, album, genre, comment, search_text, duration, format, added_at, artwork)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    .text(path), .text(title), .text(metadata.artist), .text(metadata.album),
                    .text(metadata.genre), .text(metadata.comment),
                    .text(Self.searchText(title, metadata.artist, metadata.album, metadata.genre, metadata.comment)),
                    .double(duration), .text(url.pathExtension.lowercased()),
                    .double(now.timeIntervalSince1970),
                    metadata.artwork.map { .blob($0) } ?? .null,
                ])
            return connection.changes == 1 ? connection.lastInsertRowID : nil
        }
        guard let id else { return nil }
        return try track(id: id)
    }

    /// Tira as faixas da coleção. Os arquivos de música não são tocados.
    public func remove(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try db.transaction { connection in
            var affectedPlaylists = Set<Int64>()
            for id in ids {
                let rows = try connection.query("SELECT playlist_id FROM playlist_track WHERE track_id = ?", [.int(id)])
                affectedPlaylists.formUnion(rows.compactMap { $0.int("playlist_id") })
                try connection.execute("DELETE FROM track WHERE id = ?", [.int(id)])
            }
            // As playlists de onde a faixa saiu ficam sem buraco na numeração.
            for playlistID in affectedPlaylists {
                try PlaylistStore.renumber(playlistID, connection)
            }
        }
    }

    // MARK: - Ler

    public func track(id: Int64) throws -> Track? {
        try db.run { connection in
            try connection.query("SELECT \(Self.columns) FROM track t WHERE t.id = ?", [.int(id)]).first.map(Self.track)
        }
    }

    public func tracks(
        _ filter: TrackFilter, sort: TrackSort = .addedAt, ascending: Bool = false, now: Date = .now
    ) throws -> [Track] {
        var conditions: [String] = []
        var parameters: [SQLValue] = []
        var from = "track t"
        var columns = Self.columns

        switch filter.list {
        case .all:
            break
        case .queue:
            conditions.append("t.state IN ('queued', 'analyzing')")
        case .recent:
            conditions.append("t.added_at >= ?")
            parameters.append(.double(Self.recentCutoff(now)))
        case .needsImprovement:
            conditions.append("t.needs_improvement = 1 AND t.state = 'ready'")
        case .pendingWrite:
            conditions.append("t.pending_write = 1")
        case .mashups:
            // Os mashups são pares de faixas e têm tela própria.
            conditions.append("0")
        case .dynamic:
            conditions.append(Self.dynamicCondition(filter.reference, parameters: &parameters))
        case .playlist(let id):
            from = "track t JOIN playlist_track pt ON pt.track_id = t.id AND pt.playlist_id = ?"
            parameters.append(.int(id))
            columns += ", pt.position AS playlist_position"
        }

        let search = Self.fold(filter.search.trimmingCharacters(in: .whitespaces))
        if !search.isEmpty {
            // Escapa os curingas do LIKE, para "100%" procurar o texto e não "qualquer coisa".
            let escaped = search
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            conditions.append("t.search_text LIKE ? ESCAPE '\\'")
            parameters.append(.text("%\(escaped)%"))
        }
        if !filter.keys.isEmpty {
            conditions.append("t.key_index IN (\(filter.keys.map { String($0.index) }.sorted().joined(separator: ",")))")
        }
        if let range = filter.bpmRange {
            conditions.append("t.bpm BETWEEN ? AND ?")
            parameters.append(.double(range.lowerBound))
            parameters.append(.double(range.upperBound))
        }
        if !filter.energies.isEmpty {
            conditions.append("t.energy IN (\(filter.energies.map(String.init).sorted().joined(separator: ",")))")
        }
        if !filter.genres.isEmpty {
            conditions.append("t.genre IN (\(filter.genres.map { _ in "?" }.joined(separator: ",")))")
            parameters.append(contentsOf: filter.genres.sorted().map { .text($0) })
        }

        var sql = "SELECT \(columns) FROM \(from)"
        if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
        sql += " ORDER BY " + Self.orderBy(sort, ascending: ascending, inPlaylist: { if case .playlist = filter.list { return true } else { return false } }())

        return try db.run { try $0.query(sql, parameters).map(Self.track) }
    }

    public func counts(now: Date = .now) throws -> LibraryCounts {
        try db.run { connection in
            let row = try connection.query(
                """
                SELECT COUNT(*) AS total,
                       COALESCE(SUM(state IN ('queued', 'analyzing')), 0) AS queue,
                       COALESCE(SUM(added_at >= ?), 0) AS recent,
                       COALESCE(SUM(needs_improvement = 1 AND state = 'ready'), 0) AS improve,
                       COALESCE(SUM(pending_write = 1), 0) AS pending
                FROM track
                """,
                [.double(Self.recentCutoff(now))]).first
            var counts = LibraryCounts()
            counts.all = Int(row?.int("total") ?? 0)
            counts.queue = Int(row?.int("queue") ?? 0)
            counts.recent = Int(row?.int("recent") ?? 0)
            counts.needsImprovement = Int(row?.int("improve") ?? 0)
            counts.pendingWrite = Int(row?.int("pending") ?? 0)
            return counts
        }
    }

    public func genres() throws -> [String] {
        try db.run { connection in
            try connection.query("SELECT DISTINCT genre FROM track WHERE genre != '' ORDER BY genre COLLATE NOCASE")
                .compactMap { $0.text("genre") }
        }
    }

    public func artwork(for id: Int64) throws -> Data? {
        try db.run { connection in
            try connection.query("SELECT artwork FROM track WHERE id = ?", [.int(id)]).first?.blob("artwork")
        }
    }

    /// `true` se o arquivo já está na coleção.
    public func contains(path: String) throws -> Bool {
        try db.run { connection in
            try !connection.query("SELECT 1 AS found FROM track WHERE path = ? LIMIT 1", [.text(path)]).isEmpty
        }
    }

    /// As faixas que ainda esperam análise, da mais antiga para a mais nova.
    public func queuedIDs() throws -> [Int64] {
        try db.run { connection in
            try connection.query("SELECT id FROM track WHERE state = 'queued' ORDER BY id").compactMap { $0.int("id") }
        }
    }

    // MARK: - Estado e análise

    public func setState(_ state: TrackState, for id: Int64, error: String? = nil) throws {
        try db.run { connection in
            try connection.execute(
                "UPDATE track SET state = ?, error_message = ? WHERE id = ?",
                [.text(state.rawValue), error.map { .text($0) } ?? .null, .int(id)])
        }
    }

    /// Faixas que estavam sendo analisadas quando o app fechou voltam para a fila.
    public func requeueInterrupted() throws {
        try db.run { try $0.execute("UPDATE track SET state = 'queued' WHERE state = 'analyzing'") }
    }

    /// Guarda o resultado e marca a faixa como pronta.
    public func saveAnalysis(_ analysis: TrackAnalysis, for id: Int64) throws {
        let json = try JSONEncoder().encode(analysis)
        let key = analysis.key?.key
        let chords = Self.chordSummary(analysis.chords, tempo: analysis.tempo)
        try db.run { connection in
            try connection.execute(
                """
                UPDATE track SET
                    state = 'ready', error_message = NULL, pending_write = 1,
                    bpm = CASE WHEN instr(manual_fields, 'bpm') > 0 THEN bpm ELSE ? END,
                    key_index = CASE WHEN instr(manual_fields, 'key') > 0 THEN key_index ELSE ? END,
                    key_order = CASE WHEN instr(manual_fields, 'key') > 0 THEN key_order ELSE ? END,
                    key_name = CASE WHEN instr(manual_fields, 'key') > 0 THEN key_name ELSE ? END,
                    energy = CASE WHEN instr(manual_fields, 'energy') > 0 THEN energy ELSE ? END,
                    cue_count = ?, needs_improvement = ?, analysis_json = ?, chord_loop = ?, chord_beats = ?,
                    duration = CASE WHEN ? > 0 THEN ? ELSE duration END
                WHERE id = ?
                """,
                [
                    analysis.tempo.map { .double($0.bpm) } ?? .null,
                    key.map { .int(Int64($0.index)) } ?? .null,
                    key.map { .int(Int64($0.wheelOrder)) } ?? .null,
                    key.map { .text($0.name) } ?? .null,
                    analysis.energy.map { .int(Int64($0)) } ?? .null,
                    .int(Int64(analysis.cues.count)),
                    .int(analysis.quality.needsImprovement ? 1 : 0),
                    .blob(json),
                    chords.loop.map { .text($0) } ?? .null,
                    chords.beats.map { .double($0) } ?? .null,
                    .double(analysis.fileDuration), .double(analysis.fileDuration),
                    .int(id),
                ])
        }
    }

    /// O texto da progressão principal e o ritmo das trocas, como vão para as colunas da faixa.
    /// Sem lista de acordes (análise antiga), os dois ficam vazios e a faixa entra na fila para completar.
    private static func chordSummary(_ events: [ChordEvent]?, tempo: TempoResult?) -> (loop: String?, beats: Double?) {
        guard let events else { return (nil, nil) }
        let beats = ChordNotation.beatsPerChange(events, tempo: tempo).map { ($0 * 100).rounded() / 100 }
        return (ChordNotation.encode(ChordNotation.mainProgression(events)), beats)
    }

    /// Guarda só os acordes de uma faixa já analisada. Não mexe no estado nem no que falta gravar nos arquivos.
    public func saveChords(_ events: [ChordEvent], for id: Int64) throws {
        try db.transaction { connection in
            guard let current = try Self.analysis(for: id, connection: connection) else {
                throw TrackStoreError.notAnalyzed
            }
            let updated = TrackAnalysis(
                fileDuration: current.fileDuration, analyzedSeconds: current.analyzedSeconds,
                tempo: current.tempo, key: current.key, energy: current.energy,
                cues: current.cues, segmentEnergies: current.segmentEnergies,
                quality: current.quality, waveform: current.waveform, chords: events)
            let chords = Self.chordSummary(events, tempo: current.tempo)
            try connection.execute(
                "UPDATE track SET analysis_json = ?, chord_loop = ?, chord_beats = ? WHERE id = ?",
                [
                    .blob(try JSONEncoder().encode(updated)),
                    chords.loop.map { .text($0) } ?? .null,
                    chords.beats.map { .double($0) } ?? .null,
                    .int(id),
                ])
        }
    }

    /// As faixas analisadas antes de o app saber achar acordes.
    public func idsMissingChords() throws -> [Int64] {
        try db.run { connection in
            try connection.query("SELECT id FROM track WHERE state = 'ready' AND chord_loop IS NULL ORDER BY id")
                .compactMap { $0.int("id") }
        }
    }

    /// Quantas faixas combinam com a de referência (a contagem da lista "Combinam com a faixa").
    public func dynamicCount(_ reference: DynamicReference?) throws -> Int {
        guard reference != nil else { return 0 }
        var parameters: [SQLValue] = []
        let condition = Self.dynamicCondition(reference, parameters: &parameters)
        return try db.run { connection in
            Int(try connection.query("SELECT COUNT(*) AS total FROM track t WHERE \(condition)", parameters).first?.int("total") ?? 0)
        }
    }

    /// Faixas prontas, fora a de referência, com tom compatível na roda e energia perto da dela.
    private static func dynamicCondition(_ reference: DynamicReference?, parameters: inout [SQLValue]) -> String {
        guard let reference else { return "0" }
        let keys = reference.key.compatibleKeys.map { String($0.index) }.sorted().joined(separator: ",")
        var condition = "t.state = 'ready' AND t.id != ? AND t.key_index IN (\(keys))"
        parameters.append(.int(reference.trackID))
        if let energy = reference.energy {
            condition += " AND t.energy BETWEEN ? AND ?"
            parameters.append(.int(Int64(energy - DynamicReference.energySpan)))
            parameters.append(.int(Int64(energy + DynamicReference.energySpan)))
        }
        return condition
    }

    /// O resultado da análise, já com os cues e as energias de trecho como estão hoje.
    public func analysis(for id: Int64) throws -> TrackAnalysis? {
        try db.run { try Self.analysis(for: id, connection: $0) }
    }

    public func cues(for id: Int64) throws -> [CuePoint] {
        try analysis(for: id)?.cues ?? []
    }

    /// Troca os cues da faixa. Ficam em ordem de tempo e ganham os nomes "Cue 1", "Cue 2"…
    public func replaceCues(_ cues: [CuePoint], segmentEnergies: [Int], for id: Int64) throws {
        guard cues.count <= CueDetector.maxCues else { throw TrackStoreError.tooManyCues }
        try db.transaction { connection in
            guard let current = try Self.analysis(for: id, connection: connection) else {
                throw TrackStoreError.notAnalyzed
            }
            let renamed = cues.sorted { $0.time < $1.time }.enumerated().map { index, cue in
                CuePoint(id: cue.id, time: cue.time, name: "Cue \(index + 1)", isAutomatic: cue.isAutomatic)
            }
            let updated = TrackAnalysis(
                fileDuration: current.fileDuration, analyzedSeconds: current.analyzedSeconds,
                tempo: current.tempo, key: current.key, energy: current.energy,
                cues: renamed, segmentEnergies: segmentEnergies,
                quality: current.quality, waveform: current.waveform, chords: current.chords)
            try connection.execute(
                "UPDATE track SET analysis_json = ?, cue_count = ? WHERE id = ?",
                [.blob(try JSONEncoder().encode(updated)), .int(Int64(renamed.count)), .int(id)])
        }
    }

    public func setRating(_ rating: Int, for id: Int64) throws {
        try db.run { connection in
            try connection.execute(
                "UPDATE track SET rating = ? WHERE id = ?", [.int(Int64(max(0, min(5, rating)))), .int(id)])
        }
    }

    // MARK: - Edição à mão e gravação nos arquivos

    /// Aplica a mesma edição a várias faixas. Cada campo mexido fica marcado como "editado à mão" e a
    /// faixa entra na lista das que falta gravar no arquivo.
    public func edit(ids: [Int64], _ edit: TrackEdit) throws {
        guard !ids.isEmpty, !edit.isEmpty else { return }
        try db.transaction { connection in
            for id in ids {
                guard let row = try connection.query(
                    "SELECT title, artist, album, genre, comment, manual_fields FROM track WHERE id = ?", [.int(id)]).first
                else { continue }
                var manual = Self.fields(row.text("manual_fields") ?? "")
                var text: [TrackField: String] = [:]
                for field in TrackField.textFields { text[field] = row.text(field.rawValue) ?? "" }
                var sets: [String] = []
                var parameters: [SQLValue] = []

                let typed: [(TrackField, String?)] = [
                    (.title, edit.title), (.artist, edit.artist), (.album, edit.album), (.genre, edit.genre), (.comment, edit.comment),
                ]
                for (field, value) in typed {
                    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
                    if field == .title, value.isEmpty { continue }
                    sets.append("\(field.rawValue) = ?")
                    parameters.append(.text(value))
                    text[field] = value
                    manual.insert(field)
                }

                func setKey(_ key: MusicalKey?) {
                    sets += ["key_index = ?", "key_order = ?", "key_name = ?"]
                    parameters += [
                        key.map { .int(Int64($0.index)) } ?? .null, key.map { .int(Int64($0.wheelOrder)) } ?? .null,
                        key.map { .text($0.name) } ?? .null,
                    ]
                }
                if let key = edit.key {
                    setKey(key)
                    manual.insert(.key)
                }
                if let bpm = edit.bpm, bpm.isFinite {
                    sets.append("bpm = ?")
                    parameters.append(.double(min(400, max(20, bpm))))
                    manual.insert(.bpm)
                }
                if let energy = edit.energy {
                    sets.append("energy = ?")
                    parameters.append(.int(Int64(min(10, max(1, energy)))))
                    manual.insert(.energy)
                }

                if !edit.resetToDetected.isEmpty {
                    let detected = try Self.analysis(for: id, connection: connection)
                    if edit.resetToDetected.contains(.key) {
                        setKey(detected?.key?.key)
                        manual.remove(.key)
                    }
                    if edit.resetToDetected.contains(.bpm) {
                        sets.append("bpm = ?")
                        parameters.append((detected?.tempo?.bpm).map { .double($0) } ?? .null)
                        manual.remove(.bpm)
                    }
                    if edit.resetToDetected.contains(.energy) {
                        sets.append("energy = ?")
                        parameters.append((detected?.energy).map { .int(Int64($0)) } ?? .null)
                        manual.remove(.energy)
                    }
                }

                guard !sets.isEmpty else { continue }
                sets += ["search_text = ?", "manual_fields = ?", "pending_write = 1"]
                parameters += [
                    .text(Self.searchText(text[.title] ?? "", text[.artist] ?? "", text[.album] ?? "", text[.genre] ?? "", text[.comment] ?? "")),
                    .text(Self.text(manual)), .int(id),
                ]
                try connection.execute("UPDATE track SET \(sets.joined(separator: ", ")) WHERE id = ?", parameters)
            }
        }
    }

    /// Marca todas as faixas analisadas como "a gravar". Usado quando o dono muda o jeito de gravar:
    /// os arquivos deixam de estar de acordo com os Ajustes.
    public func markAnalysedPending() throws {
        try db.run { try $0.execute("UPDATE track SET pending_write = 1 WHERE state = 'ready'") }
    }

    /// O carimbo ("6A - Energy 6") que o Clave pôs no arquivo na última gravação.
    public func writtenStamp(for id: Int64) throws -> String? {
        try db.run { connection in
            try connection.query("SELECT written_stamp FROM track WHERE id = ?", [.int(id)]).first?.text("written_stamp")
        }
    }

    /// O carimbo da última gravação e o campo onde ele foi posto.
    public func lastWrite(for id: Int64) throws -> (stamp: String, position: WritePosition?)? {
        try db.run { connection in
            guard let row = try connection.query("SELECT written_stamp, written_position FROM track WHERE id = ?", [.int(id)]).first,
                  let stamp = row.text("written_stamp") else { return nil }
            return (stamp, row.text("written_position").flatMap(WritePosition.init(rawValue:)))
        }
    }

    /// As faixas com resultado ou edição que ainda não foi para dentro do arquivo.
    public func pendingWriteIDs() throws -> [Int64] {
        try db.run { connection in
            try connection.query("SELECT id FROM track WHERE pending_write = 1 ORDER BY id").compactMap { $0.int("id") }
        }
    }

    /// Registra que o arquivo está em dia. `written` são as mudanças que o Clave gravou (`nil` se o arquivo
    /// não precisou mudar): os campos de texto gravados passam para o banco, que assim mostra o mesmo que o
    /// arquivo. `artwork` é a miniatura nova, se a capa mudou (dados vazios = ficou sem capa).
    public func markWritten(
        id: Int64, written: TagChanges?, stamp: String, position: WritePosition? = nil, artwork: Data?
    ) throws {
        try db.transaction { connection in
            guard let row = try connection.query(
                "SELECT title, artist, album, genre, comment, manual_fields FROM track WHERE id = ?", [.int(id)]).first
            else { return }
            let manual = Self.fields(row.text("manual_fields") ?? "").subtracting(TrackField.textFields)
            var sets = ["pending_write = 0", "written_stamp = ?", "written_position = ?", "manual_fields = ?"]
            var parameters: [SQLValue] = [.text(stamp), position.map { .text($0.rawValue) } ?? .null, .text(Self.text(manual))]
            if let written {
                var text: [TrackField: String] = [:]
                for field in TrackField.textFields { text[field] = row.text(field.rawValue) ?? "" }
                let gravado: [(TrackField, String?)] = [
                    (.title, written.title), (.artist, written.artist), (.album, written.album),
                    (.genre, written.genre), (.comment, written.comment),
                ]
                for (field, value) in gravado {
                    guard let value else { continue }
                    // Arquivo que ficou sem título continua aparecendo na tabela com o nome que tinha.
                    if field == .title, value.isEmpty { continue }
                    text[field] = value
                    sets.append("\(field.rawValue) = ?")
                    parameters.append(.text(value))
                }
                sets.append("search_text = ?")
                parameters.append(.text(Self.searchText(
                    text[.title] ?? "", text[.artist] ?? "", text[.album] ?? "", text[.genre] ?? "", text[.comment] ?? "")))
            }
            if let artwork {
                sets.append("artwork = ?")
                parameters.append(artwork.isEmpty ? .null : .blob(artwork))
            }
            parameters.append(.int(id))
            try connection.execute("UPDATE track SET \(sets.joined(separator: ", ")) WHERE id = ?", parameters)
        }
    }

    // MARK: - Apoio

    private static let columns = """
        t.id, t.path, t.title, t.artist, t.album, t.genre, t.comment, t.duration, t.format, t.added_at, \
        t.state, t.error_message, t.bpm, t.key_index, t.energy, t.rating, t.cue_count, t.needs_improvement, \
        t.manual_fields, t.pending_write, t.chord_loop, t.chord_beats
        """

    private static func track(_ row: Row) -> Track {
        Track(
            id: row.int("id") ?? 0,
            path: row.text("path") ?? "",
            title: row.text("title") ?? "",
            artist: row.text("artist") ?? "",
            album: row.text("album") ?? "",
            genre: row.text("genre") ?? "",
            comment: row.text("comment") ?? "",
            duration: row.double("duration") ?? 0,
            format: row.text("format") ?? "",
            addedAt: Date(timeIntervalSince1970: row.double("added_at") ?? 0),
            state: TrackState(rawValue: row.text("state") ?? "") ?? .queued,
            errorMessage: row.text("error_message"),
            bpm: row.double("bpm"),
            key: row.int("key_index").flatMap { MusicalKey(index: Int($0)) },
            energy: row.int("energy").map(Int.init),
            rating: Int(row.int("rating") ?? 0),
            cueCount: Int(row.int("cue_count") ?? 0),
            needsImprovement: row.bool("needs_improvement"),
            playlistPosition: row.int("playlist_position").map { Int($0) + 1 },
            manualFields: fields(row.text("manual_fields") ?? ""),
            pendingWrite: row.bool("pending_write"),
            chordLoop: ChordNotation.decode(row.text("chord_loop") ?? ""),
            chordBeats: row.double("chord_beats"))
    }

    private static func fields(_ text: String) -> Set<TrackField> {
        Set(text.split(separator: ",").compactMap { TrackField(rawValue: String($0)) })
    }

    private static func text(_ fields: Set<TrackField>) -> String {
        fields.map(\.rawValue).sorted().joined(separator: ",")
    }

    private static func analysis(for id: Int64, connection: Connection) throws -> TrackAnalysis? {
        guard let data = try connection.query("SELECT analysis_json FROM track WHERE id = ?", [.int(id)])
            .first?.blob("analysis_json"), !data.isEmpty else { return nil }
        return try JSONDecoder().decode(TrackAnalysis.self, from: data)
    }

    private static func orderBy(_ sort: TrackSort, ascending: Bool, inPlaylist: Bool) -> String {
        let direction = ascending ? "ASC" : "DESC"
        /// Valores vazios ficam sempre no fim, em qualquer direção.
        func nullable(_ column: String) -> String { "\(column) IS NULL, \(column) \(direction), t.id ASC" }
        func text(_ column: String) -> String { "\(column) COLLATE NOCASE \(direction), t.id ASC" }
        switch sort {
        case .title: return text("t.title")
        case .artist: return text("t.artist")
        case .genre: return text("t.genre")
        case .comment: return text("t.comment")
        case .key: return nullable("t.key_order")
        case .keyName: return nullable("t.key_name")
        case .energy: return nullable("t.energy")
        case .bpm: return nullable("t.bpm")
        case .cueCount: return "t.cue_count \(direction), t.id ASC"
        case .rating: return "t.rating \(direction), t.id ASC"
        case .addedAt: return "t.added_at \(direction), t.id \(direction)"
        case .playlistPosition:
            return inPlaylist ? "pt.position \(direction)" : "t.added_at \(direction), t.id \(direction)"
        }
    }

    private static func recentCutoff(_ now: Date) -> Double {
        now.timeIntervalSince1970 - Double(recentDays) * 86_400
    }

    /// Texto em minúsculas e sem acentos, para a busca.
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    static func searchText(_ parts: String...) -> String {
        fold(parts.joined(separator: " "))
    }
}
