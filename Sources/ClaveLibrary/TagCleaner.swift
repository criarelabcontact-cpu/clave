import Foundation

/// Uma limpeza sugerida para um campo de uma faixa. Nada muda até o dono aceitar.
public struct CleanupProposal: Identifiable, Equatable, Sendable {
    public let trackID: Int64
    public let field: TrackField
    public let before: String
    public let after: String

    public var id: String { "\(trackID)-\(field.rawValue)" }
}

/// Tira o lixo comum das tags: propaganda de site e numeração de faixa no título.
public enum TagCleaner {
    /// Endereço com "http" ou "www" na frente (qualquer terminação), ou um domínio solto com uma terminação
    /// que quase nunca é palavra de título. Terminações curtas como ".me" e ".it" só contam com "www",
    /// para não confundir com títulos escritos com pontos ("Give.It.To.Me").
    private static let site = #"(?:(?:https?://|www\.)[^\s\]\)\}]+|(?<![\w.])[a-z0-9][a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|net|org|ru|br|info|biz|ua|su|kz|cc|ws|mobi)(?:\.[a-z]{2})?(?:/[^\s\]\)\}]*)?(?![\w]))"#

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    /// Um site entre colchetes ou parênteses sai com os colchetes.
    private static let bracketedSite = regex(#"[\[\(\{][^\]\)\}]*?"# + site + #"[^\]\)\}]*[\]\)\}]"#)
    /// "Baixado de site.com", "Downloaded from site.com", "@ site.com" saem inteiros.
    private static let announcedSite = regex(
        #"(?:\b(?:downloaded\s+from|download\s+from|download\s+at|baixado\s+(?:de|do|em|no)|baixe\s+em|visite|visit|from|by|via)\s+|@\s*)?"# + site)
    private static let emptyBrackets = regex(#"[\[\(\{]\s*[\]\)\}]"#)
    private static let spaces = regex(#"\s+"#)
    private static let edgeSeparators = regex(#"^[\s\-–—|•:,;/]+|[\s\-–—|•:,;/]+$"#)
    /// Numeração de faixa: com zero na frente ("07-Nome"), ou com espaço depois do separador ("1) Nome").
    /// Número colado no nome sem nenhum dos dois ("8-Bit Heart", "7-Eleven") faz parte do título.
    private static let paddedNumber = regex(#"^\s*\(?0\d{1,2}\)?\s*[-–—_.)]+\s*(?=\p{L})"#)
    private static let spacedNumber = regex(#"^\s*\(?\d{1,3}\)?\s*[-–—_.)]+\s+(?=\p{L})"#)

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String = "") -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Tira sites e arruma os espaços. Serve para artista, álbum e comentário.
    public static func cleanText(_ text: String) -> String {
        var result = replace(bracketedSite, in: text)
        result = replace(announcedSite, in: result)
        guard result != text else { return tidy(text, edges: false) }
        return tidy(result, edges: true)
    }

    private static func tidy(_ text: String, edges: Bool) -> String {
        var result = replace(emptyBrackets, in: text)
        result = replace(spaces, in: result, with: " ")
        // Separadores soltos nas pontas só são tirados quando sobram da retirada de um site.
        if edges || result != text { result = replace(edgeSeparators, in: result) }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Um texto que é só um endereço de site, com qualquer terminação ("ClapCrate.me").
    private static let onlyASite = regex(#"^(?:https?://)?[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)*\.[a-z]{2,6}(?:/\S*)?$"#)

    /// Como `cleanText`, e ainda tira do comentário os trechos que são só um endereço de site, com qualquer
    /// terminação ("ClapCrate.me", "6A - Energy 8 - ClapCrate.me"). Isso vale só para o comentário: num
    /// artista ou título, um nome com pontos ("will.i.am") é nome mesmo.
    public static func cleanComment(_ text: String) -> String {
        let cleaned = cleanText(text)
        let parts = cleaned.components(separatedBy: " - ")
        let kept = parts.filter { part in
            onlyASite.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)) == nil
        }
        return kept.count == parts.count ? cleaned : kept.joined(separator: " - ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Como `cleanText`, e ainda tira a numeração do começo ("01 - ") e troca "_" por espaço em nomes sem espaço.
    public static func cleanTitle(_ text: String) -> String {
        var result = cleanText(text)
        let unpadded = replace(paddedNumber, in: result)
        result = unpadded != result ? unpadded : replace(spacedNumber, in: result)
        if result.contains("_"), !result.contains(" ") { result = result.replacingOccurrences(of: "_", with: " ") }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// As limpezas possíveis nas faixas dadas. Um título nunca é esvaziado.
    public static func proposals(for tracks: [Track]) -> [CleanupProposal] {
        var found: [CleanupProposal] = []
        for track in tracks {
            let title = cleanTitle(track.title)
            if !title.isEmpty, title != track.title {
                found.append(CleanupProposal(trackID: track.id, field: .title, before: track.title, after: title))
            }
            for (field, value) in [(TrackField.artist, track.artist), (.album, track.album), (.comment, track.comment)] {
                let cleaned = field == .comment ? cleanComment(value) : cleanText(value)
                // Artista e álbum nunca são esvaziados: um nome com cara de site ("Sub.Org") fica.
                if cleaned != value, field == .comment || !cleaned.isEmpty { found.append(CleanupProposal(trackID: track.id, field: field, before: value, after: cleaned)) }
            }
        }
        return found
    }
}
