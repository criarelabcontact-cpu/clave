import ClaveEngine
import Foundation

/// Como os cues do Clave entram no rekordbox.
public enum RekordboxCueKind: String, Codable, CaseIterable, Sendable {
    /// Hot cues (os botões A a H do player).
    case hot
    /// Cues de memória.
    case memory
    case both
}

public struct RekordboxExportOptions: Codable, Equatable, Sendable {
    public var cueKind = RekordboxCueKind.hot
    /// Desligado, a faixa que já tem alguma marcação no rekordbox fica de fora.
    public var replaceExistingCues = false
    public var includePlaylists = true

    public init(cueKind: RekordboxCueKind = .hot, replaceExistingCues: Bool = false, includePlaylists: Bool = true) {
        self.cueKind = cueKind
        self.replaceExistingCues = replaceExistingCues
        self.includePlaylists = includePlaylists
    }
}

/// Uma faixa do Clave com os cues dela, pronta para ser levada a outro programa.
public struct ExportTrack: Sendable {
    public let track: Track
    public let cues: [CuePoint]

    public init(track: Track, cues: [CuePoint]) {
        self.track = track
        self.cues = cues
    }
}

/// Uma playlist (ou pasta) do Clave com as faixas na ordem salva.
public struct ExportPlaylist: Sendable {
    public var name: String
    public var isFolder: Bool
    public var trackIDs: [Int64]
    public var children: [ExportPlaylist]

    public init(name: String, isFolder: Bool, trackIDs: [Int64], children: [ExportPlaylist]) {
        self.name = name
        self.isFolder = isFolder
        self.trackIDs = trackIDs
        self.children = children
    }
}

public struct RekordboxExportSummary: Equatable, Sendable {
    /// Faixas que entram na playlist "Clave Cues".
    public var exported = 0
    /// Faixas que já tinham marcação no rekordbox e por isso ficaram de fora.
    public var keptExistingCues = 0
    /// Das exportadas, quantas não estavam na coleção do rekordbox.
    public var newToRekordbox = 0
    /// Faixas do Clave que não têm cues.
    public var withoutCues = 0
    public var playlists = 0
    /// Faixas num formato que o rekordbox não lê (OGG): ficam de fora.
    public var unsupportedFormat = 0

    public init(exported: Int = 0, keptExistingCues: Int = 0, newToRekordbox: Int = 0, withoutCues: Int = 0, playlists: Int = 0,
                unsupportedFormat: Int = 0) {
        self.exported = exported
        self.keptExistingCues = keptExistingCues
        self.newToRekordbox = newToRekordbox
        self.withoutCues = withoutCues
        self.playlists = playlists
        self.unsupportedFormat = unsupportedFormat
    }
}

/// Gera o XML que o dono importa no rekordbox. O Clave não mexe no rekordbox: só escreve esse arquivo.
public enum RekordboxExport {
    public static let playlistName = "Clave Cues"
    static let folderName = "Clave"
    static let maxCues = 8
    /// Formatos que o Clave lê e o rekordbox não: mandar essas faixas só criaria faixas quebradas lá.
    static let unreadableByRekordbox: Set<String> = ["ogg", "oga"]

    // MARK: - Grade

    /// A batida da grade do rekordbox mais próxima do instante dado. Sem grade, devolve o próprio instante.
    public static func snap(_ seconds: Double, to tempos: [RekordboxTempo]) -> Double {
        let sorted = tempos.sorted { $0.inizio < $1.inizio }
        guard var segment = sorted.first else { return seconds }
        var end = sorted.count > 1 ? sorted[1].inizio : Double.infinity
        for (index, tempo) in sorted.enumerated() where tempo.inizio <= seconds {
            segment = tempo
            end = index + 1 < sorted.count ? sorted[index + 1].inizio : .infinity
        }
        let beat = 60 / segment.bpm
        let count = ((seconds - segment.inizio) / beat).rounded()
        var snapped = segment.inizio + count * beat
        if snapped >= end - 1e-9 {
            // A batida "arredondada" já seria do trecho seguinte: vale a mais próxima entre a última
            // deste trecho e a primeira do próximo.
            let before = segment.inizio + (count - 1) * beat
            snapped = abs(end - seconds) <= abs(seconds - before) ? end : before
        }
        while snapped < 0 { snapped += beat }
        return snapped
    }

    // MARK: - XML

    private struct Entry {
        var attributes: [XMLAttribute]
        var tempos: [[XMLAttribute]] = []
        var marks: [[XMLAttribute]] = []
    }

    public static func make(
        library: RekordboxLibrary, tracks: [ExportTrack], playlists: [ExportPlaylist],
        options: RekordboxExportOptions, display: KeyDisplay
    ) -> (xml: Data, summary: RekordboxExportSummary) {
        var summary = RekordboxExportSummary()
        var entries: [Entry] = []
        var idForTrack: [Int64: String] = [:]
        var nextID = (library.tracks.compactMap { Int($0.trackID) }.max() ?? 0) + 1
        let byID = Dictionary(tracks.map { ($0.track.id, $0) }, uniquingKeysWith: { first, _ in first })
        let notation: KeyDisplay = display == .name ? .name : .code

        func set(_ name: String, _ value: String, in attributes: inout [XMLAttribute]) {
            if let index = attributes.firstIndex(where: { $0.name == name }) {
                attributes[index].value = value
            } else {
                attributes.append(XMLAttribute(name: name, value: value))
            }
        }

        /// Põe a faixa na coleção do XML e devolve o identificador dela. `withCues` = com os cues e o tom do Clave.
        func emit(_ item: ExportTrack, withCues: Bool) -> String {
            let existing = library.track(forPath: item.track.path)
            var entry: Entry
            var id: String
            if let existing {
                entry = Entry(attributes: existing.attributes, tempos: existing.tempos.map(\.attributes),
                              marks: existing.marks.map(\.attributes))
                id = existing.trackID
                if id.isEmpty {
                    id = String(nextID)
                    nextID += 1
                    set("TrackID", id, in: &entry.attributes)
                }
            } else {
                id = String(nextID)
                nextID += 1
                entry = Entry(attributes: newAttributes(item.track, id: id))
                if let key = item.track.key {
                    set("Tonality", TagPlanner.keyText(key, display: notation, leadingZero: false), in: &entry.attributes)
                }
            }
            if withCues {
                if let key = item.track.key {
                    set("Tonality", TagPlanner.keyText(key, display: notation, leadingZero: false), in: &entry.attributes)
                }
                // Só chega aqui com marcas do rekordbox quando o dono mandou substituir: saem os cues dele
                // (tipo 0) e ficam loops e as outras marcas.
                let kept = (existing?.marks ?? []).filter { $0.type != 0 }
                entry.marks = kept.map(\.attributes)
                var free = (0..<maxCues).filter { number in !kept.contains { $0.num == number } }[...]
                for cue in item.cues.sorted(by: { $0.time < $1.time }).prefix(maxCues) {
                    let start = existing.map { snap(cue.time, to: $0.tempos) } ?? cue.time
                    let base = [
                        XMLAttribute(name: "Name", value: cue.name), XMLAttribute(name: "Type", value: "0"),
                        XMLAttribute(name: "Start", value: String(format: "%.3f", max(0, start))),
                    ]
                    if options.cueKind != .memory, let number = free.popFirst() {
                        entry.marks.append(base + [
                            XMLAttribute(name: "Num", value: String(number)), XMLAttribute(name: "Red", value: "40"),
                            XMLAttribute(name: "Green", value: "226"), XMLAttribute(name: "Blue", value: "20"),
                        ])
                    }
                    if options.cueKind != .hot {
                        entry.marks.append(base + [XMLAttribute(name: "Num", value: "-1")])
                    }
                }
            }
            entries.append(entry)
            idForTrack[item.track.id] = id
            return id
        }

        // 1. A playlist "Clave Cues": faixas com cues que o rekordbox ainda não marcou.
        var cueKeys: [String] = []
        for item in tracks {
            guard !unreadableByRekordbox.contains(item.track.format) else {
                summary.unsupportedFormat += 1
                continue
            }
            guard !item.cues.isEmpty else {
                summary.withoutCues += 1
                continue
            }
            let existing = library.track(forPath: item.track.path)
            if let existing, !existing.marks.isEmpty, !options.replaceExistingCues {
                summary.keptExistingCues += 1
                continue
            }
            cueKeys.append(emit(item, withCues: true))
            summary.exported += 1
            if existing == nil { summary.newToRekordbox += 1 }
        }

        // 2. As playlists do Clave. Faixa que ficou de fora acima entra aqui com a ficha como veio do rekordbox.
        func node(_ playlist: ExportPlaylist, name: String, indent: String) -> String {
            if playlist.isFolder {
                let inner = nodes(playlist.children, indent: indent + "  ")
                return "\(indent)<NODE Type=\"0\" Name=\"\(escape(name))\" Count=\"\(playlist.children.count)\">\n\(inner)\(indent)</NODE>\n"
            }
            summary.playlists += 1
            let keys = playlist.trackIDs.compactMap { id -> String? in
                if let known = idForTrack[id] { return known }
                guard let item = byID[id], !unreadableByRekordbox.contains(item.track.format) else { return nil }
                return emit(item, withCues: false)
            }
            return playlistNode(name: name, keys: keys, indent: indent)
        }
        func nodes(_ list: [ExportPlaylist], indent: String) -> String {
            // O rekordbox não aceita dois nomes iguais no mesmo nível.
            var used: Set<String> = []
            var out = ""
            for playlist in list {
                var name = playlist.name
                var number = 2
                while used.contains(name.lowercased()) {
                    name = "\(playlist.name) (\(number))"
                    number += 1
                }
                used.insert(name.lowercased())
                out += node(playlist, name: name, indent: indent)
            }
            return out
        }
        var rootNodes = ""
        var rootCount = 0
        if !cueKeys.isEmpty {
            rootNodes += playlistNode(name: playlistName, keys: cueKeys, indent: "      ")
            rootCount += 1
        }
        if options.includePlaylists, !playlists.isEmpty {
            let inner = nodes(playlists, indent: "        ")
            rootNodes += "      <NODE Type=\"0\" Name=\"\(folderName)\" Count=\"\(playlists.count)\">\n\(inner)      </NODE>\n"
            rootCount += 1
        }

        // 3. O arquivo.
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<DJ_PLAYLISTS Version=\"1.0.0\">\n"
        xml += "  <PRODUCT Name=\"Clave\" Version=\"0.3\" Company=\"\"/>\n"
        xml += "  <COLLECTION Entries=\"\(entries.count)\">\n"
        for entry in entries {
            if entry.tempos.isEmpty, entry.marks.isEmpty {
                xml += "    <TRACK\(attributes(entry.attributes))/>\n"
                continue
            }
            xml += "    <TRACK\(attributes(entry.attributes))>\n"
            for tempo in entry.tempos { xml += "      <TEMPO\(attributes(tempo))/>\n" }
            for mark in entry.marks { xml += "      <POSITION_MARK\(attributes(mark))/>\n" }
            xml += "    </TRACK>\n"
        }
        xml += "  </COLLECTION>\n  <PLAYLISTS>\n    <NODE Type=\"0\" Name=\"ROOT\" Count=\"\(rootCount)\">\n"
        xml += rootNodes
        xml += "    </NODE>\n  </PLAYLISTS>\n</DJ_PLAYLISTS>\n"
        return (Data(xml.utf8), summary)
    }

    private static func playlistNode(name: String, keys: [String], indent: String) -> String {
        var out = "\(indent)<NODE Name=\"\(escape(name))\" Type=\"1\" KeyType=\"0\" Entries=\"\(keys.count)\">\n"
        for key in keys { out += "\(indent)  <TRACK Key=\"\(escape(key))\"/>\n" }
        return out + "\(indent)</NODE>\n"
    }

    /// A ficha de uma faixa que o rekordbox ainda não conhece. Sem grade: o rekordbox faz a dele ao importar.
    private static func newAttributes(_ track: Track, id: String) -> [XMLAttribute] {
        let kinds = ["mp3": "MP3 File", "wav": "WAV File", "aif": "AIFF File", "aiff": "AIFF File", "m4a": "M4A File", "flac": "FLAC File"]
        var list = [
            XMLAttribute(name: "TrackID", value: id), XMLAttribute(name: "Name", value: track.title),
            XMLAttribute(name: "Artist", value: track.artist), XMLAttribute(name: "Album", value: track.album),
            XMLAttribute(name: "Genre", value: track.genre),
            XMLAttribute(name: "Kind", value: kinds[track.format] ?? "\(track.format.uppercased()) File"),
            XMLAttribute(name: "TotalTime", value: String(Int(track.duration.rounded()))),
        ]
        if let bpm = track.bpm { list.append(XMLAttribute(name: "AverageBpm", value: String(format: "%.2f", bpm))) }
        list += [
            XMLAttribute(name: "Comments", value: track.comment),
            XMLAttribute(name: "Rating", value: String(max(0, min(5, track.rating)) * 51)),
            XMLAttribute(name: "Location", value: RekordboxLibrary.location(forPath: track.path)),
        ]
        return list
    }

    private static func attributes(_ list: [XMLAttribute]) -> String {
        list.map { " \($0.name)=\"\(escape($0.value))\"" }.joined()
    }

    /// Texto seguro para um atributo XML: os cinco sinais reservados viram entidades e os caracteres de
    /// controle que o XML não aceita saem.
    static func escape(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            case "\n": out += "&#10;"
            case "\r": out += "&#13;"
            case "\t": out += "&#9;"
            default:
                if scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}
