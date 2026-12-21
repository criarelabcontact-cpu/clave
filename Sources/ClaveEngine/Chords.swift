import ClaveLanguage
import Accelerate
import Foundation

/// Um acorde de três notas: a fundamental (0 = Dó … 11 = Si) e se é menor.
public struct Chord: Codable, Hashable, Sendable {
    public let root: Int
    public let isMinor: Bool

    public init(root: Int, isMinor: Bool) {
        self.root = ((root % 12) + 12) % 12
        self.isMinor = isMinor
    }

    /// "Am", "F#".
    public var name: String { MusicalKey.noteNames[root] + (isMinor ? "m" : "") }

    /// As três notas, como classes de altura (0–11).
    var tones: [Int] { [root, (root + (isMinor ? 3 : 4)) % 12, (root + 7) % 12] }
}

/// Uma troca de acorde. O acorde vale deste instante até o evento seguinte; `nil` é um trecho sem acorde.
public struct ChordEvent: Codable, Equatable, Sendable {
    public let time: Double
    public let chord: Chord?

    public init(time: Double, chord: Chord?) {
        self.time = time
        self.chord = chord
    }
}

/// Acha os acordes da música, de duas em duas batidas.
public enum ChordDetector {
    static let blockBeats = 2.0
    static let blockSecondsWithoutTempo = 1.0
    static let silenceRms: Float = 1e-4
    /// Bloco com menos que esta fração da energia do bloco mais forte fica "sem acorde".
    static let energyFloor = 0.02
    /// Semelhança mínima com algum acorde para o bloco não ficar "sem acorde".
    static var minimumFit = 0.3
    /// Quanto custa trocar de acorde de um bloco para o outro; evita que o resultado fique piscando.
    static var changeCost = 0.12

    /// Os 24 acordes: os 12 maiores e os 12 menores.
    static let chords: [Chord] = (0..<12).map { Chord(root: $0, isMinor: false) } + (0..<12).map { Chord(root: $0, isMinor: true) }

    /// O desenho esperado de cada acorde nas 12 notas. Cada nota do acorde também faz soar a quinta e a
    /// terça maior acima dela (o terceiro e o quinto harmônicos), com peso menor.
    static let templates: [[Double]] = chords.map { chord in
        var values = [Double](repeating: 0, count: 12)
        for tone in chord.tones {
            values[tone] += 1
            values[(tone + 7) % 12] += 0.4
            values[(tone + 4) % 12] += 0.15
        }
        return values
    }

    public static func detect(samples: [Float], sampleRate: Double, tempo: TempoResult?) -> [ChordEvent] {
        guard !samples.isEmpty, sampleRate > 0 else { return [] }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        guard rms > silenceRms else { return [] }

        let peaks = KeyDetector.spectralPeaks(samples: samples, sampleRate: sampleRate)
        let frameCount = peaks.frameStarts.count - 1
        guard frameCount > 0, !peaks.pitches.isEmpty else { return [] }
        let tuning = KeyDetector.tuningCents(of: peaks)
        let frames = KeyDetector.frameChromas(of: peaks, tuningCents: tuning, harmonics: 1)

        // Blocos de duas batidas, encaixados na grade; sem grade, de um segundo.
        let duration = Double(samples.count) / sampleRate
        var step = blockSecondsWithoutTempo
        var origin = 0.0
        if let tempo, tempo.beatInterval.isFinite, tempo.beatInterval > 0.05, tempo.firstBeat.isFinite {
            step = blockBeats * tempo.beatInterval
            origin = tempo.firstBeat - ceil(tempo.firstBeat / step) * step
        }
        let blockCount = Int(ceil((duration - origin) / step))
        guard blockCount > 0, blockCount < 100_000 else { return [] }

        var chroma = [[Double]](repeating: [Double](repeating: 0, count: 12), count: blockCount)
        var energy = [Double](repeating: 0, count: blockCount)
        let hopSeconds = Double(KeyDetector.hop) / sampleRate
        for frame in 0..<frameCount {
            let block = min(blockCount - 1, max(0, Int((Double(frame) * hopSeconds - origin) / step)))
            for pitchClass in 0..<12 { chroma[block][pitchClass] += frames.frames[frame][pitchClass] }
            energy[block] += frames.energies[frame]
        }
        guard let strongest = energy.max(), strongest > 0 else { return [] }

        // Para cada bloco, quanto ele se parece com cada acorde. O último estado é "sem acorde".
        let none = chords.count
        var fit = [[Double]](repeating: [Double](repeating: -1, count: none + 1), count: blockCount)
        for block in 0..<blockCount {
            fit[block][none] = minimumFit
            guard energy[block] >= strongest * energyFloor else { continue }
            for (index, template) in templates.enumerated() {
                fit[block][index] = KeyDetector.correlation(chroma[block], template)
            }
        }

        // O melhor caminho pelos blocos, pagando um custo a cada troca.
        var score = fit[0]
        var cameFrom = [[Int]](repeating: [Int](repeating: 0, count: none + 1), count: blockCount)
        for block in 1..<max(1, blockCount) {
            var bestPrevious = 0
            for state in 1...none where score[state] > score[bestPrevious] { bestPrevious = state }
            var next = [Double](repeating: 0, count: none + 1)
            for state in 0...none {
                if score[state] >= score[bestPrevious] - changeCost {
                    next[state] = score[state] + fit[block][state]
                    cameFrom[block][state] = state
                } else {
                    next[state] = score[bestPrevious] - changeCost + fit[block][state]
                    cameFrom[block][state] = bestPrevious
                }
            }
            score = next
        }
        var state = 0
        for candidate in 1...none where score[candidate] > score[state] { state = candidate }
        var path = [Int](repeating: none, count: blockCount)
        for block in stride(from: blockCount - 1, through: 0, by: -1) {
            path[block] = state
            state = cameFrom[block][state]
        }
        guard path.contains(where: { $0 != none }) else { return [] }

        var events: [ChordEvent] = []
        for block in 0..<blockCount where block == 0 || path[block] != path[block - 1] {
            let time = max(0, origin + Double(block) * step)
            events.append(ChordEvent(time: time, chord: path[block] == none ? nil : chords[path[block]]))
        }
        return events
    }
}

/// Como os acordes são escritos e resumidos.
public enum ChordNotation {
    private static let majorDegrees: [Int: String] = [
        0: "I", 2: "II", 4: "III", 5: "IV", 7: "V", 9: "VI", 11: "VII",
        1: "♭II", 3: "♭III", 6: "♯IV", 8: "♭VI", 10: "♭VII",
    ]
    private static let minorDegrees: [Int: String] = [
        0: "I", 2: "II", 3: "III", 5: "IV", 7: "V", 8: "VI", 10: "VII",
        1: "♭II", 4: "♯III", 6: "♯IV", 9: "♯VI", 11: "♯VII",
    ]

    /// O grau do acorde dentro do tom, em algarismos romanos: maiúsculas para acorde maior, minúsculas para menor.
    public static func roman(_ chord: Chord, in key: MusicalKey) -> String {
        let interval = ((chord.root - key.tonic) % 12 + 12) % 12
        let degree = (key.isMinor ? minorDegrees : majorDegrees)[interval] ?? "?"
        return chord.isMinor ? degree.lowercased() : degree
    }

    /// Os acordes na ordem em que soam, sem os trechos calados e sem repetir o mesmo acorde em seguida.
    private static func sequence(_ events: [ChordEvent]) -> [Chord] {
        var result: [Chord] = []
        for chord in events.compactMap(\.chord) where result.last != chord { result.append(chord) }
        return result
    }

    /// A volta de acordes que mais se repete na música (de 2 a 8 acordes). Vazio se nada se repete.
    ///
    /// Primeiro procura uma volta regular (a música inteira girando em N acordes). Em gravações de verdade a
    /// detecção erra um acorde aqui e ali e a volta nunca fecha limpa; aí vale a sequência de 4 acordes que
    /// mais aparece (pelo menos 3 vezes), depois a de 3, depois a de 2.
    public static func mainProgression(_ events: [ChordEvent]) -> [Chord] {
        let chords = sequence(events)
        if let regular = regularLoop(chords) { return regular }
        for length in [4, 3, 2] {
            if let common = mostCommon(chords, length: length, atLeast: 3) { return shortestPeriod(common) }
        }
        return []
    }

    /// A volta em que a música gira de modo regular, se houver.
    private static func regularLoop(_ chords: [Chord]) -> [Chord]? {
        // Para cada tamanho de volta, em que fração da música o acorde se repete depois desse número de acordes.
        var fractions: [(length: Int, fraction: Double)] = []
        for length in 2...8 where chords.count >= 2 * length {
            let pairs = chords.count - length
            let matches = (0..<pairs).filter { chords[$0] == chords[$0 + length] }.count
            if matches >= length { fractions.append((length, Double(matches) / Double(pairs))) }
        }
        guard let best = fractions.map(\.fraction).max() else { return nil }
        // A volta mais curta que explica a música quase tão bem quanto a melhor.
        guard let length = fractions.first(where: { $0.fraction >= max(0.6, best - 0.15) })?.length else { return nil }
        return mostCommon(chords, length: length, atLeast: 2)
    }

    /// A sequência de `length` acordes seguidos que mais aparece; no empate, a que aparece primeiro.
    private static func mostCommon(_ chords: [Chord], length: Int, atLeast: Int) -> [Chord]? {
        guard chords.count >= length else { return nil }
        var counts: [[Chord]: (count: Int, first: Int)] = [:]
        for start in 0...(chords.count - length) {
            let window = Array(chords[start..<start + length])
            counts[window] = ((counts[window]?.count ?? 0) + 1, counts[window]?.first ?? start)
        }
        return counts.filter { $0.value.count >= atLeast }.max {
            ($0.value.count, -$0.value.first) < ($1.value.count, -$1.value.first)
        }?.key
    }

    /// "A B A B" é a volta "A B" tocada duas vezes: devolve a parte que se repete.
    private static func shortestPeriod(_ chords: [Chord]) -> [Chord] {
        for length in 1..<max(1, chords.count) where chords.count % length == 0 {
            if (0..<chords.count).allSatisfy({ chords[$0] == chords[$0 % length] }) { return Array(chords[0..<length]) }
        }
        return chords
    }

    /// De quantas em quantas batidas o acorde troca (a mediana). `nil` sem grade ou com menos de 2 intervalos.
    public static func beatsPerChange(_ events: [ChordEvent], tempo: TempoResult?) -> Double? {
        guard let tempo, tempo.beatInterval.isFinite, tempo.beatInterval > 0 else { return nil }
        let times = events.filter { $0.chord != nil }.map(\.time)
        guard times.count >= 3 else { return nil }
        let gaps = zip(times, times.dropFirst()).map { ($1 - $0) / tempo.beatInterval }.sorted()
        let middle = gaps.count / 2
        return gaps.count % 2 == 1 ? gaps[middle] : (gaps[middle - 1] + gaps[middle]) / 2
    }

    /// "a cada compasso", "2 por compasso", "a cada 2 compassos"…
    public static func rhythmText(_ beats: Double?) -> String {
        guard let beats, beats.isFinite, beats >= 0.5, beats < 100_000 else { return "—" }
        let whole = Int(beats.rounded())
        switch whole {
        case ...0: return "—"
        case 1: return L("4 por compasso")
        case 2: return L("2 por compasso")
        case 4: return L("a cada compasso")
        case let value where value % 4 == 0: return L("a cada \(value / 4) compassos")
        default: return L("a cada \(whole) batidas")
        }
    }

    /// "i – VI – III – VII". Sem tom, os nomes dos acordes.
    public static func loopText(_ chords: [Chord], in key: MusicalKey?) -> String {
        guard !chords.isEmpty else { return "—" }
        return chords.map { chord in key.map { roman(chord, in: $0) } ?? chord.name }.joined(separator: " – ")
    }

    /// "9m 5 0 7": a fundamental de cada acorde e um "m" nos menores.
    public static func encode(_ chords: [Chord]) -> String {
        chords.map { "\($0.root)\($0.isMinor ? "m" : "")" }.joined(separator: " ")
    }

    /// O inverso de `encode`. Texto que não for uma lista de acordes vira lista vazia.
    public static func decode(_ text: String) -> [Chord] {
        var result: [Chord] = []
        for part in text.split(separator: " ") {
            let isMinor = part.hasSuffix("m")
            guard let root = Int(isMinor ? part.dropLast() : part), (0..<12).contains(root) else { return [] }
            result.append(Chord(root: root, isMinor: isMinor))
        }
        return result
    }
}
