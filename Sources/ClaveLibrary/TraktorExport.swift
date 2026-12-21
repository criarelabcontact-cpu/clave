import Foundation

/// O que aconteceu ao levar cues e playlists para a coleção do Traktor.
public struct TraktorSummary: Equatable, Sendable {
    /// Faixas que ganharam os cues do Clave.
    public var updated = 0
    /// Já tinham cue ou loop no Traktor e por isso ficaram de fora.
    public var keptExistingCues = 0
    /// Faixas do Clave (com cues ou em playlists) que não estão na coleção do Traktor.
    public var notInTraktor = 0
    public var playlists = 0
    /// Nome da cópia de segurança feita antes de alterar o arquivo. Vazio = o arquivo não precisou mudar.
    public var backupName = ""

    public init() {}
}

public enum TraktorError: Error, Equatable {
    /// O arquivo não é uma coleção do Traktor (`collection.nml`).
    case notTraktorCollection
    /// Não deu para fazer a cópia de segurança; nada foi alterado.
    case backupFailed
}

/// Leva cues e playlists para o `collection.nml` do Traktor. Feito a partir de descrições de terceiros do
/// formato; não foi conferido no Traktor de verdade, e por isso vem desligado nos Ajustes.
public enum TraktorExport {
    static let folderName = "Clave"
    static let maxCues = 8

    /// Os caminhos que uma faixa do Traktor pode ter no Mac. O Traktor guarda o disco, as pastas separadas
    /// por "/:" e o nome do arquivo; no disco do sistema o caminho começa na raiz, nos outros em /Volumes.
    /// O nome do disco do sistema neste Mac ("Macintosh HD").
    static func systemBootVolume() -> String {
        (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
    }

    private static func inside(dir: String, file: String) -> String {
        let folders = dir.components(separatedBy: "/:").filter { !$0.isEmpty }
        return (folders.isEmpty ? "" : "/" + folders.joined(separator: "/")) + "/" + file
    }

    /// O caminho no Mac de uma faixa do Traktor. O Traktor guarda o disco, as pastas separadas por "/:" e o
    /// nome do arquivo; no disco do sistema o caminho começa na raiz, nos outros discos em /Volumes/Nome.
    public static func path(volume: String, dir: String, file: String, bootVolume: String) -> String {
        let rest = inside(dir: dir, file: file)
        return volume.isEmpty || volume == bootVolume ? rest : "/Volumes/\(volume)" + rest
    }

    private static func element(_ name: String, _ attributes: [(String, String)]) -> XMLElement {
        let element = XMLElement(name: name)
        for (key, value) in attributes {
            if let node = XMLNode.attribute(withName: key, stringValue: value) as? XMLNode { element.addAttribute(node) }
        }
        return element
    }

    private static func value(_ element: XMLElement, _ name: String) -> String {
        element.attribute(forName: name)?.stringValue ?? ""
    }

    /// Devolve a coleção com os cues e as playlists do Clave. Não toca em arquivo nenhum.
    public static func update(
        _ nml: Data, tracks: [ExportTrack], playlists: [ExportPlaylist], replaceExisting: Bool, bootVolume: String? = nil
    ) throws -> (nml: Data, summary: TraktorSummary) {
        guard let document = try? XMLDocument(data: nml, options: [.nodePreserveWhitespace]),
              let root = document.rootElement(), root.name == "NML",
              let collection = root.elements(forName: "COLLECTION").first else {
            throw TraktorError.notTraktorCollection
        }

        // As faixas do Traktor, pelo caminho do arquivo. Primeiro pelo disco declarado; assim a mesma pasta
        // num disco de backup não se confunde com a do Mac.
        let boot = bootVolume ?? systemBootVolume()
        var entryByPath: [String: XMLElement] = [:]
        var keyByPath: [String: String] = [:]
        var located: [(entry: XMLElement, volume: String, dir: String, file: String)] = []
        for entry in collection.elements(forName: "ENTRY") {
            guard let location = entry.elements(forName: "LOCATION").first else { continue }
            located.append((entry, value(location, "VOLUME"), value(location, "DIR"), value(location, "FILE")))
        }
        for item in located {
            let key = RekordboxLibrary.pathKey(path(volume: item.volume, dir: item.dir, file: item.file, bootVolume: boot))
            if entryByPath[key] == nil {
                entryByPath[key] = item.entry
                keyByPath[key] = item.volume + item.dir + item.file
            }
        }
        // Disco que não está ligado neste Mac com esse nome (o disco do sistema de outro Mac, por exemplo):
        // vale o caminho a partir da raiz, desde que nenhuma outra faixa já seja dona dele.
        for item in located where !item.volume.isEmpty && item.volume != boot
            && !FileManager.default.fileExists(atPath: "/Volumes/\(item.volume)") {
            let key = RekordboxLibrary.pathKey(inside(dir: item.dir, file: item.file))
            if entryByPath[key] == nil {
                entryByPath[key] = item.entry
                keyByPath[key] = item.volume + item.dir + item.file
            }
        }

        var summary = TraktorSummary()
        var missing: Set<Int64> = []
        var traktorKey: [Int64: String] = [:]

        // 1. Cues.
        for item in tracks {
            let pathKey = RekordboxLibrary.pathKey(item.track.path)
            guard let entry = entryByPath[pathKey] else {
                if !item.cues.isEmpty { missing.insert(item.track.id) }
                continue
            }
            traktorKey[item.track.id] = keyByPath[pathKey]
            guard !item.cues.isEmpty else { continue }
            // A marca de grade (tipo 4) é do Traktor e não conta como cue do dono.
            let own = entry.elements(forName: "CUE_V2").filter { value($0, "TYPE") != "4" }
            if !own.isEmpty, !replaceExisting {
                summary.keptExistingCues += 1
                continue
            }
            // Substituir: saem os cues do dono (tipo 0); loops e as outras marcas ficam.
            for cue in own where value(cue, "TYPE") == "0" {
                if let index = entry.children?.firstIndex(of: cue) { entry.removeChild(at: index) }
            }
            let used = Set(entry.elements(forName: "CUE_V2").compactMap { Int(value($0, "HOTCUE")) })
            var free = (0..<maxCues).filter { !used.contains($0) }[...]
            for (index, cue) in item.cues.sorted(by: { $0.time < $1.time }).prefix(maxCues).enumerated() {
                guard let button = free.popFirst() else { break }
                entry.addChild(element("CUE_V2", [
                    ("NAME", "Cue \(index + 1)"), ("DISPL_ORDER", "0"), ("TYPE", "0"),
                    ("START", String(format: "%.6f", max(0, cue.time) * 1000)), ("LEN", "0.000000"),
                    ("REPEATS", "-1"), ("HOTCUE", String(button)),
                ]))
            }
            summary.updated += 1
        }

        // 2. Playlists, numa pasta "Clave". Só entram as faixas que o Traktor já tem na coleção.
        if !playlists.isEmpty,
           let top = root.elements(forName: "PLAYLISTS").first?.elements(forName: "NODE").first,
           let subnodes = top.elements(forName: "SUBNODES").first {
            func node(_ playlist: ExportPlaylist) -> XMLElement {
                if playlist.isFolder {
                    let folder = element("NODE", [("TYPE", "FOLDER"), ("NAME", playlist.name)])
                    let inner = element("SUBNODES", [("COUNT", String(playlist.children.count))])
                    for child in playlist.children { inner.addChild(node(child)) }
                    folder.addChild(inner)
                    return folder
                }
                summary.playlists += 1
                let keys = playlist.trackIDs.compactMap { id -> String? in
                    if let key = traktorKey[id] { return key }
                    missing.insert(id)
                    return nil
                }
                let list = element("PLAYLIST", [
                    ("ENTRIES", String(keys.count)), ("TYPE", "LIST"),
                    ("UUID", UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()),
                ])
                for key in keys {
                    let entry = XMLElement(name: "ENTRY")
                    entry.addChild(element("PRIMARYKEY", [("TYPE", "TRACK"), ("KEY", key)]))
                    list.addChild(entry)
                }
                let item = element("NODE", [("TYPE", "PLAYLIST"), ("NAME", playlist.name)])
                item.addChild(list)
                return item
            }
            // A pasta "Clave" de uma exportação anterior é trocada, não duplicada.
            for old in subnodes.elements(forName: "NODE") where value(old, "TYPE") == "FOLDER" && value(old, "NAME") == folderName {
                if let index = subnodes.children?.firstIndex(of: old) { subnodes.removeChild(at: index) }
            }
            subnodes.addChild(node(ExportPlaylist(name: folderName, isFolder: true, trackIDs: [], children: playlists)))
            subnodes.attribute(forName: "COUNT")?.stringValue = String(subnodes.elements(forName: "NODE").count)
        }

        summary.notInTraktor = missing.count
        return (serialized(document, root: root, original: nml), summary)
    }

    private static let controls: [(raw: String, placeholder: String, entity: String)] = [
        ("\n", "\u{E00A}", "&#10;"), ("\r", "\u{E00D}", "&#13;"), ("\t", "\u{E009}", "&#9;"),
    ]

    /// O texto do arquivo. Quebras de linha e tabulações dentro de atributos (um comentário de várias linhas)
    /// saem como `&#10;`, `&#13;` e `&#9;`: escritas ao pé da letra, quem relê o arquivo as troca por espaço.
    /// A primeira linha (a declaração XML) volta como estava no arquivo original.
    private static func serialized(_ document: XMLDocument, root: XMLElement, original: Data) -> Data {
        func protect(_ element: XMLElement) {
            for attribute in element.attributes ?? [] {
                guard var text = attribute.stringValue, text.rangeOfCharacter(from: .newlines) != nil || text.contains("\t") else { continue }
                for control in controls { text = text.replacingOccurrences(of: control.raw, with: control.placeholder) }
                attribute.stringValue = text
            }
            for child in element.children ?? [] {
                if let inner = child as? XMLElement { protect(inner) }
            }
        }
        protect(root)
        // Aspas duplas em todos os atributos, como o próprio Traktor escreve.
        var text = String(decoding: document.xmlData(options: [.nodeUseDoubleQuotes]), as: UTF8.self)
        for control in controls { text = text.replacingOccurrences(of: control.placeholder, with: control.entity) }
        let declaration = #"^<\?xml[^>]*\?>"#
        let head = String(decoding: original.prefix(300), as: UTF8.self)
        if let theirs = head.range(of: declaration, options: .regularExpression),
           let mine = text.range(of: declaration, options: .regularExpression) {
            text.replaceSubrange(mine, with: head[theirs])
        }
        return Data(text.utf8)
    }

    /// Altera o `collection.nml` escolhido pelo dono. Antes de qualquer mudança faz uma cópia de segurança
    /// ao lado do arquivo e confere a cópia. Se não houver nada a mudar, o arquivo não é tocado.
    public static func apply(
        to collection: URL, tracks: [ExportTrack], playlists: [ExportPlaylist], replaceExisting: Bool, now: Date = .now
    ) throws -> TraktorSummary {
        guard let original = try? Data(contentsOf: collection) else { throw TraktorError.notTraktorCollection }
        var result = try update(original, tracks: tracks, playlists: playlists, replaceExisting: replaceExisting)
        guard result.summary.updated > 0 || result.summary.playlists > 0 else { return result.summary }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backup = collection.deletingLastPathComponent()
            .appendingPathComponent("\(collection.lastPathComponent).clave-\(formatter.string(from: now)).bak")
        do {
            try FileManager.default.copyItem(at: collection, to: backup)
        } catch {
            throw TraktorError.backupFailed
        }
        guard (try? Data(contentsOf: backup)) == original else { throw TraktorError.backupFailed }
        try result.nml.write(to: collection, options: .atomic)
        result.summary.backupName = backup.lastPathComponent
        return result.summary
    }
}
