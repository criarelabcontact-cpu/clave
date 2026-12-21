import ClaveEngine
import Foundation

public enum Appearance: String, Codable, Sendable, CaseIterable {
    case system, light, dark
}

/// As preferências do dono, guardadas no mesmo banco da coleção.
public final class SettingsStore: @unchecked Sendable {
    let db: Database

    public init(db: Database) {
        self.db = db
    }

    /// Como o tom é escrito: código, nome musical ou os dois.
    public var keyDisplay: KeyDisplay {
        get { read("keyDisplay").flatMap(KeyDisplay.init(rawValue:)) ?? .code }
        set { write("keyDisplay", newValue.rawValue) }
    }

    public var appearance: Appearance {
        get { read("appearance").flatMap(Appearance.init(rawValue:)) ?? .system }
        set { write("appearance", newValue.rawValue) }
    }

    /// Separar os stems sozinho quando uma faixa entra num deck.
    public var stemsAutomatic: Bool {
        get { read("stemsAutomatic").map { $0 == "1" } ?? true }
        set { write("stemsAutomatic", newValue ? "1" : "0") }
    }

    /// Volume do player, de 0 a 1.
    public var volume: Double {
        get { read("volume").flatMap(Double.init) ?? 0.8 }
        set { write("volume", String(max(0, min(1, newValue)))) }
    }

    /// Como os resultados são gravados nos arquivos.
    public var writeSettings: WriteSettings {
        get {
            read("writeSettings").flatMap { try? JSONDecoder().decode(WriteSettings.self, from: Data($0.utf8)) } ?? WriteSettings()
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { write("writeSettings", String(decoding: data, as: UTF8.self)) }
        }
    }

    /// O que levar para o rekordbox, o Serato e o Traktor.
    public var exportSettings: ExportSettings {
        get {
            read("exportSettings").flatMap { try? JSONDecoder().decode(ExportSettings.self, from: Data($0.utf8)) } ?? ExportSettings()
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { write("exportSettings", String(decoding: data, as: UTF8.self)) }
        }
    }

    private func read(_ key: String) -> String? {
        try? db.run { connection in
            try connection.query("SELECT value FROM setting WHERE key = ?", [.text(key)]).first?.text("value")
        }
    }

    private func write(_ key: String, _ value: String) {
        try? db.run { connection in
            try connection.execute(
                "INSERT INTO setting (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                [.text(key), .text(value)])
        }
    }
}
