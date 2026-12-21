import Foundation

/// Um texto para a pessoa, escrito em português no código. Os valores postos no meio do texto ficam
/// separados dele, para a tradução poder mudar as palavras e a ordem sem perder os valores:
/// `"\(n) faixas"` vira a chave `"%@ faixas"` com o valor `n` à parte.
public struct LText: ExpressibleByStringInterpolation, Sendable {
    /// O texto em português com `%@` no lugar de cada valor. É por ele que a tradução é procurada.
    public let key: String
    public let arguments: [String]

    public init(stringLiteral value: String) {
        key = value
        arguments = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
            arguments.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        public mutating func appendInterpolation<Value>(_ value: Value) {
            key += "%@"
            arguments.append(String(describing: value))
        }
    }

    /// Põe os valores num modelo: `%@` recebe o próximo valor, `%2$@` recebe o segundo (para a tradução
    /// trocar a ordem). Um `%` sozinho é só um sinal de porcentagem, e um lugar sem valor fica como está.
    public func rendered(_ template: String) -> String {
        guard !arguments.isEmpty, template.contains("%") else { return template }
        var result = ""
        var next = 0
        var rest = Substring(template)
        while let percent = rest.firstIndex(of: "%") {
            result += rest[..<percent]
            let after = rest[rest.index(after: percent)...]
            let digits = after.prefix(while: \.isWholeNumber)
            if after.first == "@" {
                if next < arguments.count {
                    result += arguments[next]
                } else {
                    result += "%@"
                }
                next += 1
                rest = after.dropFirst()
            } else if !digits.isEmpty, after.dropFirst(digits.count).hasPrefix("$@"),
                      let position = Int(digits), position >= 1, position <= arguments.count {
                result += arguments[position - 1]
                rest = after.dropFirst(digits.count + 2)
            } else {
                result += "%"
                rest = after
            }
        }
        result += rest
        return result
    }
}
