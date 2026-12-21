import Foundation

/// Um atributo de um elemento XML, na forma em que veio do arquivo.
public struct XMLAttribute: Equatable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// Um trecho da grade de batidas do rekordbox: onde começa e em que BPM.
public struct RekordboxTempo: Equatable, Sendable {
    public var inizio: Double
    public var bpm: Double
    public var attributes: [XMLAttribute]
}

/// Uma marcação do rekordbox (cue, loop…). `num` -1 = cue de memória; 0 em diante = hot cue.
public struct RekordboxMark: Equatable, Sendable {
    public var attributes: [XMLAttribute]
    public var type: Int
    public var num: Int
}

/// Uma faixa como está no XML exportado pelo rekordbox. Os atributos são guardados todos, na ordem do
/// arquivo, para voltarem iguais no XML que o Clave gera.
public struct RekordboxTrack: Equatable, Sendable {
    public var attributes: [XMLAttribute]
    public var tempos: [RekordboxTempo]
    public var marks: [RekordboxMark]
    public var trackID: String
    /// O caminho do arquivo, tirado de `Location`. `nil` quando a faixa não tem lugar.
    public var path: String?

    public func value(_ name: String) -> String? {
        attributes.first { $0.name == name }?.value
    }
}

public enum RekordboxError: Error, Equatable {
    /// O arquivo não é um XML de coleção exportado pelo rekordbox.
    case notRekordboxXML
    /// O arquivo é o XML que o próprio Clave gerou, não a coleção exportada pelo dono.
    case madeByClave
}

/// A coleção do dono, lida do XML que ele exporta pelo rekordbox (Arquivo → Exportar coleção em formato xml).
/// O Clave só lê esse arquivo; nunca abre o banco do rekordbox.
public struct RekordboxLibrary: Sendable {
    public private(set) var tracks: [RekordboxTrack] = []
    private var index: [String: Int] = [:]

    /// `allowingClaveOutput` serve para conferir o arquivo que o próprio Clave gerou; no uso normal ele é
    /// recusado, para não ser tomado pela coleção do dono.
    public init(data: Data, allowingClaveOutput: Bool = false) throws {
        guard let document = try? XMLDocument(data: data, options: []),
              let root = document.rootElement(), root.name == "DJ_PLAYLISTS" else {
            throw RekordboxError.notRekordboxXML
        }
        func attributes(_ element: XMLElement) -> [XMLAttribute] {
            (element.attributes ?? []).map { XMLAttribute(name: $0.name ?? "", value: $0.stringValue ?? "") }
        }
        // O arquivo que o Clave gera fica ao lado do exportado pelo dono. Lido por engano como "a coleção",
        // nenhuma faixa teria cue no rekordbox e todas iriam por cima.
        if !allowingClaveOutput, root.elements(forName: "PRODUCT").first?.attribute(forName: "Name")?.stringValue == "Clave" {
            throw RekordboxError.madeByClave
        }
        /// Só números de verdade: "nan", "inf" e valores absurdos contam como ausentes.
        func number(_ list: [XMLAttribute], _ name: String) -> Double? {
            guard let value = list.first(where: { $0.name == name }).flatMap({ Double($0.value.replacingOccurrences(of: ",", with: ".")) }),
                  value.isFinite, abs(value) < 1e9 else { return nil }
            return value
        }
        for collection in root.elements(forName: "COLLECTION") {
            for element in collection.elements(forName: "TRACK") {
                let list = attributes(element)
                let tempos = element.elements(forName: "TEMPO").compactMap { tempo -> RekordboxTempo? in
                    let own = attributes(tempo)
                    guard let inizio = number(own, "Inizio"), let bpm = number(own, "Bpm"), bpm > 0, bpm < 10_000 else { return nil }
                    return RekordboxTempo(inizio: inizio, bpm: bpm, attributes: own)
                }
                let marks = element.elements(forName: "POSITION_MARK").map { mark -> RekordboxMark in
                    let own = attributes(mark)
                    return RekordboxMark(attributes: own, type: Int(number(own, "Type") ?? 0), num: Int(number(own, "Num") ?? -1))
                }
                let location = list.first { $0.name == "Location" }?.value
                let track = RekordboxTrack(
                    attributes: list, tempos: tempos, marks: marks,
                    trackID: list.first { $0.name == "TrackID" }?.value ?? "",
                    path: location.flatMap(Self.path(fromLocation:)))
                if let path = track.path, index[Self.pathKey(path)] == nil { index[Self.pathKey(path)] = tracks.count }
                tracks.append(track)
            }
        }
    }

    /// A faixa do rekordbox que aponta para este arquivo, sem diferenciar maiúsculas nem a forma dos acentos.
    public func track(forPath path: String) -> RekordboxTrack? {
        guard !path.isEmpty, let position = index[Self.pathKey(path)] else { return nil }
        return tracks[position]
    }

    /// "file://localhost/Users/dj/Minha%20m%C3%BAsica.mp3" → "/Users/dj/Minha música.mp3".
    public static func path(fromLocation location: String) -> String? {
        for prefix in ["file://localhost", "file://"] where location.hasPrefix(prefix) {
            let rest = String(location.dropFirst(prefix.count))
            guard rest.hasPrefix("/") else { return nil }
            return percentDecoded(rest)
        }
        return nil
    }

    /// Troca cada `%XX` pelo byte correspondente. Um "%" que não é código (pasta "100% pista") fica como está,
    /// para a faixa não deixar de ser reconhecida por causa dele.
    static func percentDecoded(_ text: String) -> String {
        func hex(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 65...70: return byte - 55
            case 97...102: return byte - 87
            default: return nil
            }
        }
        let source = Array(text.utf8)
        var bytes: [UInt8] = []
        var index = 0
        while index < source.count {
            if source[index] == 37, index + 2 < source.count, let high = hex(source[index + 1]), let low = hex(source[index + 2]) {
                bytes.append(high << 4 | low)
                index += 3
            } else {
                bytes.append(source[index])
                index += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")

    /// O caminho no formato de `Location`: tudo que não é letra, algarismo ou `-._~/` vira `%XX`.
    public static func location(forPath path: String) -> String {
        "file://localhost" + (path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path)
    }

    static func pathKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }
}
