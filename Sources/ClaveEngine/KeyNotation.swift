import Foundation

/// Um dos 24 tons: tônica (0 = Dó … 11 = Si) e modo.
///
/// O código "1A–12B" põe os tons num círculo de quintas: o número é a casa,
/// "A" é menor e "B" é maior. Tons na mesma casa, ou em casas vizinhas com a
/// mesma letra, combinam entre si.
public struct MusicalKey: Hashable, Codable, Sendable {
    public let tonic: Int
    public let isMinor: Bool

    public init(tonic: Int, isMinor: Bool) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.isMinor = isMinor
    }

    /// 0–11 são os maiores (Dó…Si), 12–23 os menores.
    public init?(index: Int) {
        guard (0..<24).contains(index) else { return nil }
        self.init(tonic: index % 12, isMinor: index >= 12)
    }

    /// Aceita "8A", "08A", "12b".
    public init?(code: String) {
        let text = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard let letter = text.last, letter == "A" || letter == "B",
              let number = Int(text.dropLast()), (1...12).contains(number) else { return nil }
        self.init(number: number, isMinor: letter == "A")
    }

    init(number: Int, isMinor: Bool) {
        // Inverso de `number`: 7 é o seu próprio inverso módulo 12.
        let majorTonic = (((number - 8) * 7) % 12 + 12) % 12
        self.init(tonic: isMinor ? majorTonic + 9 : majorTonic, isMinor: isMinor)
    }

    public var index: Int { tonic + (isMinor ? 12 : 0) }

    /// Casa no círculo, de 1 a 12. Um tom menor fica na casa do seu relativo maior.
    public var number: Int {
        let majorTonic = isMinor ? (tonic + 3) % 12 : tonic
        return ((majorTonic * 7) % 12 + 7) % 12 + 1
    }

    public var letter: String { isMinor ? "A" : "B" }
    public var code: String { "\(number)\(letter)" }
    public var paddedCode: String { (number < 10 ? "0" : "") + code }

    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Nome musical, sempre com sustenidos: "Am", "D#m", "G".
    public var name: String { Self.noteNames[tonic] + (isMinor ? "m" : "") }

    /// O próprio tom, as duas casas vizinhas com a mesma letra e a mesma casa na outra letra.
    public var compatibleKeys: [MusicalKey] {
        let previous = number == 1 ? 12 : number - 1
        let next = number == 12 ? 1 : number + 1
        return [
            self,
            MusicalKey(number: previous, isMinor: isMinor),
            MusicalKey(number: next, isMinor: isMinor),
            MusicalKey(number: number, isMinor: !isMinor),
        ]
    }

    /// Os 24 tons na ordem 1A, 1B, 2A … 12B.
    public static let all: [MusicalKey] = (1...12).flatMap { number in
        [MusicalKey(number: number, isMinor: true), MusicalKey(number: number, isMinor: false)]
    }

    /// Posição na ordem 1A, 1B … 12B (0–23), usada para ordenar.
    public var wheelOrder: Int { (number - 1) * 2 + (isMinor ? 0 : 1) }
}

/// Como o tom é escrito na tela e nos arquivos.
public enum KeyDisplay: String, Codable, Sendable, CaseIterable {
    case code, name, both
}

extension MusicalKey {
    public func text(_ display: KeyDisplay) -> String {
        switch display {
        case .code: return code
        case .name: return name
        case .both: return "\(code) · \(name)"
        }
    }
}
