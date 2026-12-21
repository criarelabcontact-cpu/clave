import ClaveEngine
import ClaveTags
import Foundation

/// Decide o que precisa mudar num arquivo para ele ficar com os resultados do Clave, do jeito escolhido
/// nos Ajustes. Só entram na lista os campos cujo valor final é diferente do que já está no arquivo, de
/// modo que gravar duas vezes não muda nada na segunda.
public enum TagPlanner {
    /// Recebe a capa original (se houver) e devolve a capa com o tom.
    public typealias Cover = (_ original: Data?) -> Data?

    // MARK: - Textos

    public static func keyText(_ key: MusicalKey, display: KeyDisplay, leadingZero: Bool) -> String {
        let code = leadingZero ? key.paddedCode : key.code
        switch display {
        case .code: return code
        case .name: return key.name
        case .both: return "\(code)/\(key.name)"
        }
    }

    /// O BPM vai para o arquivo como número inteiro: é o que o formato M4A guarda e o que o padrão das tags pede.
    public static func bpmText(_ bpm: Double) -> String {
        String(Int(bpm.rounded()))
    }

    static func energyText(_ energy: Int) -> String { "Energy \(energy)" }

    /// O texto que o Clave escreve: "6A - Energy 6", "6A - 124 - Energy 6", "Energy 6" ou "6A".
    public static func stamp(key: MusicalKey?, bpm: Double?, energy: Int?, settings: WriteSettings, display: KeyDisplay) -> String {
        var parts: [String] = []
        if settings.content != .energy, let key { parts.append(keyText(key, display: display, leadingZero: settings.leadingZero)) }
        if settings.content == .keyBpmEnergy, let bpm { parts.append(bpmText(bpm)) }
        if settings.content != .key, let energy { parts.append(energyText(energy)) }
        return parts.joined(separator: " - ")
    }

    // MARK: - Tirar o carimbo antigo

    private static let code = #"(?:0?[1-9]|1[0-2])[AB]"#
    private static let note = #"[A-G][#b]?m?"#
    private static let energy = #"Energy (?:10|[1-9])"#
    /// Carimbos que dá para reconhecer sem dúvida: os que têm código da roda ou "Energy N". Um nome de
    /// nota sozinho ("A - Minha Música") não entra, porque pode ser parte do texto.
    private static let recognizable =
        "(?:\(code)(?:/\(note))?(?: - \\d{2,3})?(?: - \(energy))?|\(note)(?: - \\d{2,3})? - \(energy)|\(energy))"
    private static let leading = try! NSRegularExpression(pattern: "^\(recognizable)(?: - |$)")
    private static let trailing = try! NSRegularExpression(pattern: "(?:^| - )\(recognizable)$")
    private static let energyPrefix = try! NSRegularExpression(pattern: "^\(energy)(?: - |$)")

    private static func removing(_ regex: NSRegularExpression, from text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    /// Devolve o texto sem o carimbo do Clave: o da última gravação (`previousStamp`) e os reconhecíveis.
    public static func strip(_ text: String, previousStamp: String?) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let previous = previousStamp, !previous.isEmpty {
            if result == previous {
                result = ""
            } else if result.hasPrefix(previous + " - ") {
                result = String(result.dropFirst(previous.count + 3))
            } else if result.hasSuffix(" - " + previous) {
                result = String(result.dropLast(previous.count + 3))
            }
        }
        result = removing(leading, from: result)
        result = removing(trailing, from: result)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func join(_ first: String, _ second: String) -> String {
        [first, second].filter { !$0.isEmpty }.joined(separator: " - ")
    }

    private static func sameNumber(_ a: String, _ b: String) -> Bool {
        guard let x = Double(a.replacingOccurrences(of: ",", with: ".")),
              let y = Double(b.replacingOccurrences(of: ",", with: ".")) else { return a == b }
        return x.rounded() == y.rounded()
    }

    // MARK: - O plano

    /// `track` é a faixa como está no banco; `current`, o que está escrito no arquivo agora.
    public static func changes(
        for track: Track, current: TagData, settings: WriteSettings, display: KeyDisplay,
        previousStamp: String?, previousPosition: WritePosition? = nil, cover: Cover
    ) -> TagChanges {
        var changes = TagChanges()
        let stamp = stamp(key: track.key, bpm: track.bpm, energy: track.energy, settings: settings, display: display)

        func field(_ position: WritePosition) -> TrackField {
            switch position {
            case .beforeArtist: return .artist
            case .beforeTitle, .afterTitle: return .title
            case .beforeComment, .replaceComment: return .comment
            }
        }
        let stampedNow = field(settings.position)
        let stampedBefore = previousPosition.map(field)
        /// Tira o carimbo antigo de um texto. O da última gravação só é procurado no campo onde foi posto:
        /// um título "A - Minha Música" não é carimbo só porque o tom da faixa é Lá.
        func clean(_ text: String, _ field: TrackField) -> String {
            var result = strip(text, previousStamp: field == stampedBefore ? previousStamp : nil)
            // Carimbo que é só o nome do tom ("Gm") não dá para reconhecer sozinho. Se o Clave não lembra do
            // que gravou (arquivo reimportado), a pista é o campo de tom do próprio arquivo.
            if field == stampedNow, settings.content == .key, !current.key.isEmpty {
                result = strip(result, previousStamp: current.key)
            }
            return result
        }
        // Texto base: o que o dono digitou no Clave, se ele editou o campo; senão, o que está no arquivo.
        func base(_ field: TrackField, edited: String, inFile: String) -> String {
            clean(track.manualFields.contains(field) ? edited : inFile, field)
        }
        var title = base(.title, edited: track.title, inFile: current.title)
        var artist = base(.artist, edited: track.artist, inFile: current.artist)
        var comment = base(.comment, edited: track.comment, inFile: current.comment)
        if !stamp.isEmpty {
            switch settings.position {
            // Título e artista podem estar vazios para o leitor do Clave e mesmo assim aparecer na tabela
            // (o nome do arquivo no lugar do título, por exemplo). Nesse caso a base é o que a tabela
            // mostra, para o campo não virar só o carimbo. O comentário fica de fora dessa regra: o que o
            // sistema chama de comentário pode ser dado técnico de outro programa.
            case .beforeArtist:
                if artist.isEmpty { artist = clean(track.artist, .artist) }
                artist = join(stamp, artist)
            case .beforeTitle, .afterTitle:
                if title.isEmpty { title = clean(track.title, .title) }
                title = settings.position == .beforeTitle ? join(stamp, title) : join(title, stamp)
            case .beforeComment:
                comment = join(stamp, comment)
            case .replaceComment:
                comment = stamp
            }
        }
        if title != current.title { changes.title = title }
        if artist != current.artist { changes.artist = artist }
        if comment != current.comment { changes.comment = comment }
        if track.manualFields.contains(.album), track.album != current.album { changes.album = track.album }
        if track.manualFields.contains(.genre), track.genre != current.genre { changes.genre = track.genre }

        // Campos próprios de tom e BPM.
        if settings.writeKeyField, let key = track.key {
            let text = keyText(key, display: display == .name ? .name : .code, leadingZero: settings.leadingZero)
            if text != current.key { changes.key = text }
        }
        if settings.writeBpmField, let bpm = track.bpm {
            let text = bpmText(bpm)
            if !sameNumber(text, current.bpm) { changes.bpm = text }
        }

        // Energia num campo à parte. O que o Clave pôs antes num campo que deixou de ser usado sai.
        let energyStamp = track.energy.map(energyText) ?? ""
        var grouping = removing(energyPrefix, from: current.grouping)
        var label = current.label
        let labelIsOurs = removing(energyPrefix, from: label).isEmpty && !label.isEmpty
        switch settings.energyField {
        case .none:
            if labelIsOurs { label = "" }
        case .beforeGrouping:
            grouping = join(energyStamp, grouping)
            if labelIsOurs { label = "" }
        case .replaceLabel:
            if !energyStamp.isEmpty { label = energyStamp }
        }
        if grouping != current.grouping { changes.grouping = grouping }
        if label != current.label { changes.label = label }

        // Capa.
        let hasMark = !current.coverMark.isEmpty
        if settings.coverStyle == .original {
            if hasMark {
                changes.coverMark = ""
                if let original = current.backupArtwork {
                    changes.artwork = .set(original)
                    changes.backupArtwork = .remove
                } else {
                    changes.artwork = .remove
                }
            }
        } else if let key = track.key {
            let keyLabel = keyText(key, display: display == .name ? .name : .code, leadingZero: settings.leadingZero)
            let mark = "\(settings.coverStyle.rawValue)|\(keyLabel)|\(track.energy ?? 0)"
            if current.coverMark != mark || current.artwork == nil {
                let original = hasMark ? current.backupArtwork : current.artwork
                if let image = cover(original) {
                    changes.artwork = .set(image)
                    changes.coverMark = mark
                    if !hasMark, let original { changes.backupArtwork = .set(original) }
                }
            }
        }
        return changes
    }
}
