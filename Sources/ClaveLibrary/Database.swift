import ClaveLanguage
import Foundation
import SQLite3

public enum DatabaseError: Error, Equatable {
    case open(String)
    case sql(String)
}

/// Um valor guardado ou lido do banco.
enum SQLValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

/// Uma linha de resultado, com acesso pelo nome da coluna.
struct Row {
    fileprivate let values: [String: SQLValue]

    func int(_ column: String) -> Int64? {
        switch values[column] {
        case .int(let value): return value
        case .double(let value): return Int64(value)
        default: return nil
        }
    }

    func double(_ column: String) -> Double? {
        switch values[column] {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }

    func text(_ column: String) -> String? {
        if case .text(let value) = values[column] { return value }
        return nil
    }

    func blob(_ column: String) -> Data? {
        if case .blob(let value) = values[column] { return value }
        return nil
    }

    func bool(_ column: String) -> Bool { (int(column) ?? 0) != 0 }
}

/// Acesso direto ao SQLite. Só existe dentro de `Database.run`, que garante um uso por vez.
final class Connection {
    fileprivate let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    fileprivate init(handle: OpaquePointer) {
        self.handle = handle
    }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }
    var changes: Int { Int(sqlite3_changes(handle)) }

    func execute(_ sql: String, _ parameters: [SQLValue] = []) throws {
        _ = try query(sql, parameters)
    }

    @discardableResult
    func query(_ sql: String, _ parameters: [SQLValue] = []) throws -> [Row] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw DatabaseError.sql(message)
        }
        defer { sqlite3_finalize(statement) }

        for (offset, parameter) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch parameter {
            case .null: result = sqlite3_bind_null(statement, index)
            case .int(let value): result = sqlite3_bind_int64(statement, index, value)
            case .double(let value): result = sqlite3_bind_double(statement, index, value)
            case .text(let value): result = sqlite3_bind_text(statement, index, value, -1, Self.transient)
            case .blob(let value):
                result = value.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(value.count), Self.transient)
                }
            }
            guard result == SQLITE_OK else { throw DatabaseError.sql(message) }
        }

        var rows: [Row] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw DatabaseError.sql(message) }
            var values: [String: SQLValue] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: values[name] = .int(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: values[name] = .double(sqlite3_column_double(statement, column))
                case SQLITE_TEXT: values[name] = .text(String(cString: sqlite3_column_text(statement, column)))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    if let bytes = sqlite3_column_blob(statement, column), count > 0 {
                        values[name] = .blob(Data(bytes: bytes, count: count))
                    } else {
                        values[name] = .blob(Data())
                    }
                default: values[name] = .null
                }
            }
            rows.append(Row(values: values))
        }
        return rows
    }

    private var message: String { String(cString: sqlite3_errmsg(handle)) }
}

/// O banco da coleção. Todo acesso passa por uma fila, um de cada vez.
public final class Database: @unchecked Sendable {
    private let connection: Connection
    private let queue = DispatchQueue(label: "clave.database")

    /// Abre (ou cria) o banco no arquivo dado, criando a pasta se preciso.
    public convenience init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(path: url.path)
        try run { try $0.execute("PRAGMA journal_mode = WAL") }
    }

    /// Abre o banco parando numa versão antiga do esquema. Só para os testes de migração.
    convenience init(url: URL, schemaVersion: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(path: url.path, schemaVersion: schemaVersion)
    }

    /// Banco só na memória, para os testes.
    public static func inMemory() throws -> Database {
        try Database(path: ":memory:")
    }

    private init(path: String, schemaVersion: Int? = nil) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? L("sem memória")
            sqlite3_close(handle)
            throw DatabaseError.open(message)
        }
        connection = Connection(handle: handle)
        try run {
            try $0.execute("PRAGMA foreign_keys = ON")
            try Self.migrate($0, upTo: schemaVersion)
        }
    }

    deinit {
        sqlite3_close(connection.handle)
    }

    /// Executa um bloco com acesso exclusivo ao banco.
    func run<T>(_ body: (Connection) throws -> T) throws -> T {
        try queue.sync { try body(connection) }
    }

    /// Como `run`, mas tudo ou nada: se o bloco lançar um erro, nenhuma mudança fica.
    func transaction<T>(_ body: (Connection) throws -> T) throws -> T {
        try queue.sync {
            try connection.execute("BEGIN IMMEDIATE")
            do {
                let result = try body(connection)
                try connection.execute("COMMIT")
                return result
            } catch {
                try? connection.execute("ROLLBACK")
                throw error
            }
        }
    }

    // MARK: - Esquema

    private static let migrations: [String] = [
        // Versão 1
        """
        CREATE TABLE track (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL UNIQUE,
            title TEXT NOT NULL DEFAULT '',
            artist TEXT NOT NULL DEFAULT '',
            album TEXT NOT NULL DEFAULT '',
            genre TEXT NOT NULL DEFAULT '',
            comment TEXT NOT NULL DEFAULT '',
            search_text TEXT NOT NULL DEFAULT '',
            duration REAL NOT NULL DEFAULT 0,
            format TEXT NOT NULL DEFAULT '',
            added_at REAL NOT NULL,
            state TEXT NOT NULL DEFAULT 'queued',
            error_message TEXT,
            bpm REAL,
            key_index INTEGER,
            key_order INTEGER,
            key_name TEXT,
            energy INTEGER,
            rating INTEGER NOT NULL DEFAULT 0,
            cue_count INTEGER NOT NULL DEFAULT 0,
            needs_improvement INTEGER NOT NULL DEFAULT 0,
            analysis_json BLOB,
            artwork BLOB
        );
        CREATE INDEX track_state ON track(state);
        CREATE TABLE playlist (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            parent_id INTEGER REFERENCES playlist(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            emoji TEXT NOT NULL DEFAULT '',
            is_folder INTEGER NOT NULL DEFAULT 0,
            position INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE playlist_track (
            playlist_id INTEGER NOT NULL REFERENCES playlist(id) ON DELETE CASCADE,
            track_id INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            PRIMARY KEY (playlist_id, track_id)
        );
        CREATE TABLE setting (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """,
        // Versão 2: o que o dono editou à mão e o que ainda falta gravar nos arquivos.
        """
        ALTER TABLE track ADD COLUMN manual_fields TEXT NOT NULL DEFAULT '';
        ALTER TABLE track ADD COLUMN pending_write INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE track ADD COLUMN written_stamp TEXT;
        ALTER TABLE track ADD COLUMN written_position TEXT;
        UPDATE track SET pending_write = 1 WHERE state = 'ready'
        """,
        // Versão 3: a progressão de acordes de cada faixa e os mashups favoritos.
        """
        ALTER TABLE track ADD COLUMN chord_loop TEXT;
        ALTER TABLE track ADD COLUMN chord_beats REAL;
        CREATE TABLE mashup (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            track_a INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            track_b INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
            rating INTEGER NOT NULL DEFAULT 0,
            shift_a INTEGER NOT NULL DEFAULT 0,
            shift_b INTEGER NOT NULL DEFAULT 0,
            master_bpm REAL,
            created_at REAL NOT NULL,
            UNIQUE (track_a, track_b)
        )
        """,
    ]

    private static func migrate(_ connection: Connection, upTo limit: Int? = nil) throws {
        let current = Int(try connection.query("PRAGMA user_version").first?.int("user_version") ?? 0)
        let target = min(limit ?? migrations.count, migrations.count)
        guard current < target else { return }
        for version in current..<target {
            try connection.execute("BEGIN IMMEDIATE")
            do {
                for statement in migrations[version].components(separatedBy: ";") {
                    let sql = statement.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !sql.isEmpty { try connection.execute(sql) }
                }
                try connection.execute("PRAGMA user_version = \(version + 1)")
                try connection.execute("COMMIT")
            } catch {
                try? connection.execute("ROLLBACK")
                throw error
            }
        }
    }
}
