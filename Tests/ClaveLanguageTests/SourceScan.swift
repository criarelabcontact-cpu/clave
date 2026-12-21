import Foundation

/// Um texto entre aspas achado no código.
struct ScannedLiteral {
    var file: String
    var line: Int
    /// O texto como o programa o vê, com `%@` no lugar de cada valor: a chave da tradução.
    var key: String
    /// Só as palavras escritas, sem os valores.
    var plain: String
    /// É o argumento de `L(...)`.
    var wrapped: Bool
    /// Está dentro de um valor de outro texto, como em `"a \(x ? "b" : "c")"`.
    var nested: Bool
    var multiline: Bool
    var raw: Bool
    /// Onde começa (na primeira aspa, ou no `#` de um texto cru) e onde acaba (depois da última).
    var start: Int
    var end: Int
}

struct ScannedSource {
    var file: String
    var characters: [Character]
    var literals: [ScannedLiteral]
    /// O código com os comentários e o conteúdo dos textos trocados por espaços, nas mesmas posições.
    var masked: [Character]
}

/// Lê um arquivo Swift o bastante para achar os textos entre aspas, sem se enganar com comentários nem
/// com aspas dentro de valores.
enum SourceScan {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func sources(in folders: [String]) throws -> [ScannedSource] {
        var result: [ScannedSource] = []
        for folder in folders {
            let base = root.appendingPathComponent("Sources").appendingPathComponent(folder)
            let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
            for url in files.sorted(by: { $0.path < $1.path }) {
                let text = try String(contentsOf: url, encoding: .utf8)
                result.append(scan(text, file: String(url.path.dropFirst(root.path.count + 1))))
            }
        }
        return result
    }

    static func scan(_ text: String, file: String) -> ScannedSource {
        var scanner = Scanner(characters: Array(text), file: file)
        scanner.run()
        return ScannedSource(file: file, characters: scanner.characters, literals: scanner.literals, masked: scanner.masked)
    }

    private struct Scanner {
        let characters: [Character]
        let file: String
        var masked: [Character]
        var literals: [ScannedLiteral] = []
        private var lineStarts: [Int] = [0]

        init(characters: [Character], file: String) {
            self.characters = characters
            self.file = file
            masked = characters
            for (index, character) in characters.enumerated() where character == "\n" {
                lineStarts.append(index + 1)
            }
        }

        private func at(_ index: Int) -> Character? {
            index >= 0 && index < characters.count ? characters[index] : nil
        }

        private func line(of index: Int) -> Int {
            var low = 0, high = lineStarts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if lineStarts[middle] <= index { low = middle } else { high = middle - 1 }
            }
            return low + 1
        }

        private mutating func blank(_ range: Range<Int>) {
            for index in range where masked[index] != "\n" {
                masked[index] = " "
            }
        }

        mutating func run() {
            var index = 0
            while index < characters.count {
                let character = characters[index]
                if character == "/", at(index + 1) == "/" {
                    var end = index
                    while end < characters.count, characters[end] != "\n" { end += 1 }
                    blank(index..<end)
                    index = end
                } else if character == "/", at(index + 1) == "*" {
                    var end = index + 2
                    while end < characters.count, !(characters[end] == "*" && at(end + 1) == "/") { end += 1 }
                    end = min(end + 2, characters.count)
                    blank(index..<end)
                    index = end
                } else if character == "#", at(index + 1) == "\"" {
                    index = rawLiteral(at: index)
                } else if character == "\"" {
                    index = literal(at: index, nested: false)
                } else {
                    index += 1
                }
            }
        }

        /// `#"..."#`: sem valores no meio e sem escapes. Serve para padrões de busca, nunca para a tela.
        private mutating func rawLiteral(at start: Int) -> Int {
            var end = start + 2
            while end < characters.count, !(characters[end] == "\"" && at(end + 1) == "#") { end += 1 }
            let text = String(characters[min(start + 2, characters.count)..<min(end, characters.count)])
            end = min(end + 2, characters.count)
            blank((start + 2)..<max(start + 2, end - 2))
            literals.append(ScannedLiteral(
                file: file, line: line(of: start), key: text, plain: text, wrapped: false, nested: false,
                multiline: false, raw: true, start: start, end: end))
            return end
        }

        private func isWrapped(_ start: Int) -> Bool {
            var index = start - 1
            while let character = at(index), character == " " || character == "\n" || character == "\t" { index -= 1 }
            guard at(index) == "(", at(index - 1) == "L" else { return false }
            guard let before = at(index - 2) else { return true }
            return !(before.isLetter || before.isNumber || before == "_" || before == ".")
        }

        /// Lê um texto a partir da aspa de abertura e devolve a posição depois da de fechamento.
        private mutating func literal(at start: Int, nested: Bool) -> Int {
            let multiline = at(start + 1) == "\"" && at(start + 2) == "\""
            let delimiter = multiline ? 3 : 1
            var key = "", plain = ""
            var index = start + delimiter
            var contentRanges: [Range<Int>] = []
            var pieceStart = index

            func closes(_ index: Int) -> Bool {
                guard at(index) == "\"" else { return false }
                return !multiline || (at(index + 1) == "\"" && at(index + 2) == "\"")
            }

            while index < characters.count, !closes(index) {
                let character = characters[index]
                if character == "\\", let next = at(index + 1) {
                    if next == "(" {
                        contentRanges.append(pieceStart..<index)
                        var depth = 1
                        index += 2
                        while index < characters.count, depth > 0 {
                            let inside = characters[index]
                            if inside == "\"" {
                                index = literal(at: index, nested: true)
                                continue
                            }
                            if inside == "(" { depth += 1 }
                            if inside == ")" { depth -= 1 }
                            index += 1
                        }
                        key += "%@"
                        pieceStart = index
                        continue
                    }
                    switch next {
                    case "n": key += "\n"; plain += "\n"
                    case "t": key += "\t"; plain += "\t"
                    case "r": key += "\r"; plain += "\r"
                    case "0": key += "\0"; plain += "\0"
                    case "u":
                        var end = index + 2
                        var hex = ""
                        if at(end) == "{" {
                            end += 1
                            while let digit = at(end), digit != "}" { hex.append(digit); end += 1 }
                        }
                        if let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) {
                            key.unicodeScalars.append(scalar)
                            plain.unicodeScalars.append(scalar)
                        }
                        index = end + 1
                        continue
                    case "\n":
                        break
                    default:
                        key.append(next)
                        plain.append(next)
                    }
                    index += 2
                    continue
                }
                key.append(character)
                plain.append(character)
                index += 1
            }
            contentRanges.append(pieceStart..<min(index, characters.count))
            for range in contentRanges where range.lowerBound <= range.upperBound {
                blank(range)
            }
            let end = min(index + delimiter, characters.count)
            literals.append(ScannedLiteral(
                file: file, line: line(of: start), key: key, plain: plain, wrapped: isWrapped(start), nested: nested,
                multiline: multiline, raw: false, start: start, end: end))
            return end
        }
    }
}

extension ScannedSource {
    func line(of index: Int) -> Int {
        characters[..<min(index, characters.count)].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    /// Os trechos do código que são o valor inicial de uma propriedade guardada (num tipo ou no arquivo):
    /// `static let x = ...`, `let y = ...`, `var z = ...`. Um texto traduzido ali ficaria parado no idioma
    /// em que o app abriu.
    func storedPropertyInitializers() -> [(line: Int, range: Range<Int>)] {
        enum Scope { case type, other }
        var scopes: [Scope] = []
        var result: [(line: Int, range: Range<Int>)] = []
        var index = 0
        var statementStart = 0
        let typeWords: Set<String> = ["struct", "class", "enum", "extension", "actor", "protocol"]

        func words(_ range: Range<Int>) -> [String] {
            String(masked[range]).split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).map(String.init)
        }

        while index < masked.count {
            let character = masked[index]
            if character == "{" {
                let head = words(statementStart..<index)
                // `class var x: T { ... }` abre um corpo de propriedade, não um tipo.
                let opensType = head.contains(where: typeWords.contains) && !head.contains("var") && !head.contains("func")
                scopes.append(opensType ? .type : .other)
                statementStart = index + 1
            } else if character == "}" {
                if !scopes.isEmpty { scopes.removeLast() }
                statementStart = index + 1
            } else if character == "\n" || character == ";" {
                let inType = scopes.last.map { $0 == .type } ?? true
                if inType {
                    let head = words(statementStart..<index)
                    if (head.contains("let") || head.contains("var")), !head.contains("func"), !head.contains("case"),
                       let equals = (statementStart..<index).first(where: { position in
                           position > 0 && masked[position] == "=" && masked[position + 1] != "=" && masked[position - 1] != "="
                               && masked[position - 1] != "!" && masked[position - 1] != "<" && masked[position - 1] != ">"
                       }) {
                        // O valor vai até o fim da linha em que todos os parênteses, colchetes e chaves fecham.
                        var depth = 0
                        var end = equals + 1
                        while end < masked.count {
                            let inside = masked[end]
                            if inside == "(" || inside == "[" || inside == "{" { depth += 1 }
                            if inside == ")" || inside == "]" || inside == "}" { depth -= 1 }
                            if depth < 0 { break }
                            if inside == "\n", depth == 0 { break }
                            end += 1
                        }
                        result.append((line: line(of: equals), range: equals..<end))
                        index = end
                        statementStart = end
                        continue
                    }
                }
                statementStart = index + 1
            }
            index += 1
        }
        return result
    }
}
