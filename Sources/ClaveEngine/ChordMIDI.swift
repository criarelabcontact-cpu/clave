import Foundation

/// Escreve os acordes de uma faixa num arquivo MIDI, para abrir num programa de produção.
public enum ChordMIDI {
    static let ticksPerBeat = 480

    /// Arquivo MIDI de uma trilha só (formato 0), no andamento da faixa: cada acorde vira três notas
    /// seguradas até o acorde seguinte, ou até `end`. Trechos sem acorde ficam em silêncio.
    public static func data(events: [ChordEvent], bpm: Double, end: Double) -> Data {
        let tempo = bpm.isFinite && bpm >= 20 && bpm <= 400 ? bpm : 120
        func ticks(_ seconds: Double) -> Int {
            guard seconds.isFinite, seconds > 0 else { return 0 }
            return Int(min(seconds * tempo / 60 * Double(ticksPerBeat), 1e9).rounded())
        }

        var track: [UInt8] = []
        var cursor = 0
        func add(at tick: Int, _ bytes: [UInt8]) {
            track += variableLength(max(0, tick - cursor)) + bytes
            cursor = max(cursor, tick)
        }
        let micros = Int((60_000_000 / tempo).rounded())
        add(at: 0, [0xFF, 0x51, 0x03, UInt8(micros >> 16 & 0xFF), UInt8(micros >> 8 & 0xFF), UInt8(micros & 0xFF)])

        for (index, event) in events.enumerated() {
            guard let chord = event.chord else { continue }
            let start = ticks(event.time)
            let stop = ticks(index + 1 < events.count ? events[index + 1].time : end)
            guard stop > start, start >= cursor else { continue }
            // Posição fundamental, com a nota mais grave entre Dó3 e Si3.
            let root = 48 + chord.root
            let notes = [root, root + (chord.isMinor ? 3 : 4), root + 7].map { UInt8($0) }
            for note in notes { add(at: start, [0x90, note, 0x50]) }
            for note in notes { add(at: stop, [0x80, note, 0x00]) }
        }
        add(at: cursor, [0xFF, 0x2F, 0x00])

        var file: [UInt8] = [0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1]
        file += [UInt8(ticksPerBeat >> 8), UInt8(ticksPerBeat & 0xFF)]
        file += [0x4D, 0x54, 0x72, 0x6B]
        file += [UInt8(track.count >> 24 & 0xFF), UInt8(track.count >> 16 & 0xFF), UInt8(track.count >> 8 & 0xFF), UInt8(track.count & 0xFF)]
        return Data(file + track)
    }

    /// Número em "tamanho variável" do MIDI: sete bits por byte, o mais significativo primeiro.
    static func variableLength(_ value: Int) -> [UInt8] {
        var bytes = [UInt8(value & 0x7F)]
        var rest = value >> 7
        while rest > 0 {
            bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
            rest >>= 7
        }
        return bytes
    }
}
