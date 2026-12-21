import AVFoundation
import ClaveEngine
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

/// Sons de teste para os decks, sempre a 44,1 kHz.
enum DeckSound {
    static let rate = 44_100

    /// Um valor diferente em cada quadro, para conferir de onde cada pedaço do som veio.
    static func ramp(seconds: Double) -> [Float] {
        let count = Int(seconds * Double(rate))
        return (0..<count).map { Float($0) / Float(count) }
    }

    /// Estalos curtos (10 ms de 1 kHz, começando forte) em cada batida.
    static func clicks(bpm: Double, seconds: Double, firstBeat: Double = 0) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * Double(rate)))
        let length = rate / 100
        var beat = 0
        while true {
            let start = Int(((firstBeat + Double(beat) * 60 / bpm) * Double(rate)).rounded())
            guard start + length < samples.count else { break }
            for index in 0..<length {
                let fade = 1 - Float(index) / Float(length)
                samples[start + index] = 0.8 * fade * Float(cos(2 * Double.pi * 1_000 * Double(index) / Double(rate)))
            }
            beat += 1
        }
        return samples
    }

    static func sine(_ frequency: Double, seconds: Double, amplitude: Float = 0.5) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / Double(rate))) }
    }

    static func silence(seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * Double(rate))) }

    /// Onde cada estalo começa: o primeiro quadro acima do limiar depois de `quiet` segundos de quietude.
    static func onsets(_ samples: [Float], threshold: Float = 0.2, quiet: Double = 0.1) -> [Int] {
        var result: [Int] = []
        var quietUntil = 0
        for (index, value) in samples.enumerated() where abs(value) > threshold {
            if index >= quietUntil { result.append(index) }
            quietUntil = index + Int(quiet * Double(rate))
        }
        return result
    }

    /// Onde fica o ponto mais forte de cada estalo, sabendo de quanto em quanto tempo eles vêm.
    /// É mais estável que o começo do estalo quando o som passou pela mudança de andamento.
    static func peaks(_ samples: [Float], every beat: Double) -> [Int] {
        guard let first = samples.firstIndex(where: { abs($0) > 0.15 }) else { return [] }
        var result: [Int] = []
        var count = 0
        while true {
            let center = Double(first) + Double(count) * beat
            let low = max(0, Int(center - beat / 4)), high = Int(center + beat / 4)
            guard high < samples.count else { break }
            var best = low
            for index in low..<high where abs(samples[index]) > abs(samples[best]) { best = index }
            result.append(best)
            count += 1
        }
        return result
    }

    /// A frequência de uma senoide, contando as vezes em que ela cruza o zero subindo.
    static func frequency(_ samples: ArraySlice<Float>) -> Double {
        let values = Array(samples)
        var crossings = 0
        for index in 1..<values.count where values[index - 1] <= 0 && values[index] > 0 { crossings += 1 }
        return Double(crossings) * Double(rate) / Double(values.count)
    }

    /// Grava um WAV em ponto flutuante com a taxa e os canais dados.
    static func write(_ channels: [[Float]], sampleRate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels.count,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let count = channels[0].count
        guard count > 0 else { return }
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for (index, channel) in channels.enumerated() {
            channel.withUnsafeBufferPointer { buffer.floatChannelData![index].update(from: $0.baseAddress!, count: count) }
        }
        try file.write(from: buffer)
    }
}

@MainActor
struct DeckEngineTests {
    static func audio(_ left: [Float], _ right: [Float]? = nil) -> DeckAudio {
        DeckAudio(left: left, right: right ?? left)
    }

    static func values(_ audio: DeckAudio, _ range: Range<Int>) -> [Float] {
        Array(UnsafeBufferPointer(start: audio.left + range.lowerBound, count: range.count))
    }

    static func close(_ a: [Float], _ b: [Float], tolerance: Float = 1e-5) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// Um motor sem alto-falante, com o volume geral no máximo e os volumes já assentados.
    static func engine() throws -> DeckEngine {
        let engine = DeckEngine(offline: true)
        engine.masterVolume = 1
        // Ciclos inteiros de 512 quadros, para não sobrar som de antes do teste na fila de saída.
        _ = try engine.renderOffline(frames: 512 * 18)
        return engine
    }

    /// O som sai um pouco depois de lido (a unidade de andamento segura cerca de 90 ms).
    /// Devolve esse atraso, em quadros, e o que saiu depois dele.
    static func heard(_ output: [Float]) throws -> (lag: Int, samples: [Float]) {
        let lag = try #require(output.firstIndex { $0 != 0 })
        #expect(lag < 6_000)
        return (lag, Array(output[lag...]))
    }

    /// `output`, descontado o atraso, é igual ao começo de `expected`.
    static func matches(_ output: [Float], _ expected: [Float], lag: Int) -> Bool {
        guard output.count > lag else { return false }
        let got = Array(output[lag...])
        return expected.count >= got.count && close(got, Array(expected[0..<got.count]))
    }

    // MARK: - Ler o arquivo

    @Test func decodesMonoAnd48kToStereo44k() throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Dois segundos mono a 48 kHz, com um estalo exatamente em 1 s.
        var mono = [Float](repeating: 0, count: 96_000)
        for index in 0..<480 { mono[48_000 + index] = 0.8 * Float(cos(2 * Double.pi * 1_000 * Double(index) / 48_000)) }
        let url = folder.appendingPathComponent("mono48.wav")
        try DeckSound.write([mono], sampleRate: 48_000, to: url)

        let audio = try DeckAudio.decode(url: url)
        #expect(abs(audio.duration - 2) < 0.005)
        #expect(!audio.wasCut)
        let left = Self.values(audio, 0..<audio.frames)
        let right = Array(UnsafeBufferPointer(start: audio.right, count: audio.frames))
        #expect(left == right)
        let onset = try #require(DeckSound.onsets(left).first)
        #expect(abs(onset - 44_100) < 45)       // a menos de 1 ms do lugar

        // Estéreo a 44,1 kHz entra como está, cada canal no seu lado.
        let stereo = folder.appendingPathComponent("estereo.wav")
        let ramp = DeckSound.ramp(seconds: 0.5)
        try DeckSound.write([ramp, ramp.map { -$0 }], sampleRate: 44_100, to: stereo)
        let same = try DeckAudio.decode(url: stereo)
        #expect(same.frames == ramp.count)
        #expect(Self.values(same, 0..<same.frames) == ramp)
        #expect(Array(UnsafeBufferPointer(start: same.right, count: same.frames)) == ramp.map { -$0 })
    }

    @Test func longFileIsCutAndSaysSo() throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("longa.wav")
        try DeckSound.write([DeckSound.ramp(seconds: 3)], sampleRate: 44_100, to: url)
        let audio = try DeckAudio.decode(url: url, maxSeconds: 1)
        #expect(abs(audio.duration - 1) < 0.001)
        #expect(abs(audio.fileDuration - 3) < 0.001)
        #expect(audio.wasCut)
        #expect(DeckAudio.maxSeconds == 900)
    }

    @Test func missingAndUnreadableFilesThrow() throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect { try DeckAudio.decode(url: folder.appendingPathComponent("sumiu.wav")) } throws: { error in
            (error as? CocoaError)?.code == .fileNoSuchFile
        }
        let garbage = folder.appendingPathComponent("lixo.wav")
        try Data("isto não é áudio".utf8).write(to: garbage)
        #expect(throws: AudioDecodeError.unreadable) { try DeckAudio.decode(url: garbage) }
        let empty = folder.appendingPathComponent("vazio.wav")
        try DeckSound.write([[]], sampleRate: 44_100, to: empty)
        #expect(throws: AudioDecodeError.empty) { try DeckAudio.decode(url: empty) }
    }

    @Test func oggDecodesAndLeavesNoTemporaryFile() throws {
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try Fixtures.ogg(in: folder, name: "deck-\(UUID().uuidString).ogg")
        let audio = try DeckAudio.decode(url: url)
        #expect(abs(audio.duration - 1) < 0.1)
        let prefix = "clave-ogg-"
        let stem = url.deletingPathExtension().lastPathComponent
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix(prefix) && $0.contains(stem) }
        #expect(leftovers.isEmpty)
    }

    // MARK: - Tocar

    @Test func rendersWhatWasLoadedFromTheAskedPosition() throws {
        let engine = try Self.engine()
        let ramp = DeckSound.ramp(seconds: 3).map { $0 + 0.1 }
        engine.install(Self.audio(ramp, ramp.map { -$0 }), on: .a)
        #expect(engine.duration(.a) == 3)
        engine.seek(.a, to: 1)
        #expect(engine.time(.a) == 1)
        engine.play(.a)
        let out = try engine.renderOffline(seconds: 0.5)
        let lag = try Self.heard(out.left).lag
        #expect(Self.matches(out.left, Array(ramp[44_100...]), lag: lag))
        #expect(Self.matches(out.right, ramp[44_100...].map { -$0 }, lag: lag))
        engine.refresh()
        #expect(engine.isPlaying(.a))
        #expect(!engine.isPlaying(.b))
        // A leitura está em 1,5 s (ou até um ciclo de 512 quadros adiante); o que se ouve vem cerca de 90 ms atrás.
        #expect((1.5..<1.513).contains(engine.inputTime(.a)))
        #expect(abs(engine.time(.a) - (engine.inputTime(.a) - Double(lag) / 44_100)) < 0.005)
    }

    @Test func pausedDeckIsSilentAndKeepsItsPlace() throws {
        let engine = try Self.engine()
        let ramp = DeckSound.ramp(seconds: 3).map { $0 + 0.1 }
        engine.install(Self.audio(ramp), on: .a)
        engine.play(.a)
        let first = try engine.renderOffline(seconds: 0.25)
        engine.pause(.a)
        let quiet = try engine.renderOffline(seconds: 0.25)
        engine.refresh()
        #expect(!engine.isPlaying(.a))
        #expect((0.25..<0.263).contains(engine.time(.a)))
        let place = engine.time(.a)
        engine.play(.a)
        let second = try engine.renderOffline(seconds: 0.5)
        // Tirando os silêncios, saiu a música em ordem: nenhum quadro perdido, nenhum repetido.
        let music = (first.left + quiet.left + second.left).filter { $0 != 0 }
        #expect(music.count > 22_050)
        #expect(Self.close(music, Array(ramp[0..<music.count])))
        // Depois de esvaziar o que estava a caminho do alto-falante, a pausa é silêncio.
        let lag = try Self.heard(first.left).lag
        #expect(quiet.left[(lag + 600)...].allSatisfy { $0 == 0 })
        // E a música parou exatamente onde o deck disse que parou.
        #expect((first.left + quiet.left).filter { $0 != 0 }.count == Int((place * 44_100).rounded()))
    }

    @Test func endOfTrackStopsTheDeck() throws {
        let engine = try Self.engine()
        let ramp = DeckSound.ramp(seconds: 0.3).map { $0 + 0.1 }
        engine.install(Self.audio(ramp), on: .a)
        engine.play(.a)
        let out = try engine.renderOffline(seconds: 1)
        let lag = try Self.heard(out.left).lag
        #expect(Self.matches(out.left, ramp + [Float](repeating: 0, count: 44_100), lag: lag))
        engine.refresh()
        #expect(!engine.isPlaying(.a))
        #expect(abs(engine.time(.a) - 0.3) < 0.001)
        // Tocar de novo no fim recomeça do zero.
        engine.play(.a)
        let again = try engine.renderOffline(seconds: 0.2)
        #expect(Self.matches(again.left, ramp, lag: try Self.heard(again.left).lag))
    }

    @Test func crossfaderAndVolumesScaleEachDeck() throws {
        let engine = try Self.engine()
        engine.install(Self.audio([Float](repeating: 0.5, count: 44_100 * 20)), on: .a)
        engine.install(Self.audio([Float](repeating: 0.25, count: 44_100 * 20)), on: .b)
        engine.start(a: 0, b: 0)
        /// O valor em que a saída se assenta depois de uma mudança de volume.
        func level() throws -> Float { try engine.renderOffline(seconds: 0.5).left.last ?? -1 }

        #expect(engine.crossfader == 0.5)
        #expect(abs(try level() - 0.375) < 0.01)           // no meio: metade de cada um
        engine.crossfader = 0
        #expect(abs(try level() - 0.5) < 0.01)             // só o deck A, inteiro
        engine.crossfader = 1
        #expect(abs(try level() - 0.25) < 0.01)            // só o deck B, inteiro
        engine.crossfader = 0.75
        #expect(abs(try level() - 1.0 / 3) < 0.01)         // um terço do A, dois terços do B
        engine.crossfader = 0.5
        engine.setVolume(0.5, for: .a)
        #expect(engine.volume(.a) == 0.5)
        #expect(abs(try level() - 1.0 / 3) < 0.01)
        engine.masterVolume = 0.5
        #expect(abs(try level() - 1.0 / 6) < 0.01)
        engine.masterVolume = 0
        #expect(abs(try level()) < 0.001)
        // Valores fora da faixa são presos a 0…1.
        engine.setVolume(7, for: .b)
        #expect(engine.volume(.b) == 1)
        engine.crossfader = -4
        #expect(engine.crossfader == 0)
    }

    @Test func twoLoudTracksDoNotClipTogether() throws {
        // Achado da revisão: duas faixas quase no máximo somavam 1,58 na saída, que corta tudo acima de 1.
        let engine = try Self.engine()
        engine.install(Self.audio([Float](repeating: 0.99, count: 44_100 * 4)), on: .a)
        engine.install(Self.audio([Float](repeating: 0.99, count: 44_100 * 4)), on: .b)
        engine.start(a: 0, b: 0)
        let out = try engine.renderOffline(seconds: 2)
        #expect((out.left.max() ?? 9) <= 1.0)
        #expect(abs((out.left.last ?? 0) - 0.99) < 0.01)
        // Sozinho, um deck toca inteiro.
        engine.install(nil, on: .b)
        #expect(abs((try engine.renderOffline(seconds: 1).left.last ?? 0) - 0.99) < 0.01)
    }

    @Test func liveRenderPathKeepsDecksTogether() throws {
        // O mesmo caminho que o app usa para tocar (renderização manual em modo de tempo real, pela ponte),
        // só que sem o motor de saída: nada soa. A saída de som de verdade pede pedaços de tamanhos irregulares.
        let engine = DeckEngine(output: .manual)
        engine.masterVolume = 1
        engine.install(Self.audio(DeckSound.clicks(bpm: 122, seconds: 60), DeckSound.silence(seconds: 60)), on: .a)
        engine.install(Self.audio(DeckSound.silence(seconds: 60), DeckSound.clicks(bpm: 126, seconds: 60)), on: .b)
        engine.setRate(124.0 / 122, for: .a)
        engine.setRate(124.0 / 126, for: .b)
        engine.start(a: 0, b: 0)
        var left: [Float] = [], right: [Float] = []
        var turn = 0
        while left.count < 44_100 * 40 {
            let piece = try engine.renderOffline(frames: [471, 470, 512, 441, 1_024][turn % 5])
            left += piece.left
            right += piece.right
            turn += 1
        }
        let beat = 60 / 124.0 * 44_100
        let first = DeckSound.peaks(left, every: beat), second = DeckSound.peaks(right, every: beat)
        #expect(first.count > 75)
        #expect(first.count == second.count)
        let gaps = zip(first, second).map { $1 - $0 }
        #expect((gaps.map { abs($0) }.max() ?? 9_999) < 265)          // 6 ms
        let early = gaps.prefix(10).reduce(0, +) / 10, late = gaps.suffix(10).reduce(0, +) / 10
        #expect(abs(late - early) < 90)
        engine.refresh()
        #expect(engine.isPlaying(.a) && engine.isPlaying(.b))
    }

    @Test func decodingStopsWhenCancelled() async throws {
        // Trocar de ideia depressa não pode deixar várias faixas inteiras sendo lidas para nada.
        let folder = try Fixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("longa.wav")
        try DeckSound.write([DeckSound.ramp(seconds: 120)], sampleRate: 44_100, to: url)
        let task = Task.detached { try DeckAudio.decode(url: url) }
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        // Sem cancelar, a mesma leitura termina.
        #expect(try DeckAudio.decode(url: url).duration == 120)
    }

    @Test func mutedDeckKeepsRunning() throws {
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.ramp(seconds: 5)), on: .a)
        engine.install(Self.audio(DeckSound.ramp(seconds: 5)), on: .b)
        engine.crossfader = 0                         // o deck B fica mudo
        engine.start(a: 0, b: 0)
        _ = try engine.renderOffline(seconds: 2)
        engine.refresh()
        #expect((2.0..<2.013).contains(engine.inputTime(.b)))
        #expect(engine.inputTime(.a) == engine.inputTime(.b))
    }

    @Test func bothDecksStartInTheSameCycle() throws {
        let engine = try Self.engine()
        var first = DeckSound.silence(seconds: 2), second = DeckSound.silence(seconds: 2)
        first[1_000] = 0.4
        second[5_000] = 0.3
        engine.install(Self.audio(first), on: .a)
        engine.install(Self.audio(second), on: .b)
        // A começa do zero e B de 4 000 quadros: os dois estalos têm de sair no mesmo quadro.
        engine.start(a: 0, b: 4_000.0 / 44_100)
        let out = try engine.renderOffline(seconds: 0.3)
        let loud = out.left.indices.filter { out.left[$0] != 0 }
        #expect(loud.count == 1)
        // Com os dois decks carregados cada um sai pela metade (0,4 e 0,3 → 0,2 + 0,15).
        #expect(abs((loud.first.map { out.left[$0] } ?? 0) - 0.35) < 1e-4)
        engine.refresh()
        #expect(engine.isPlaying(.a) && engine.isPlaying(.b))
    }

    /// Toca estalos de `bpmA` (canal esquerdo) e `bpmB` (canal direito) casados em `master` e devolve
    /// a distância, em quadros, entre cada batida de um e a do outro.
    static func gaps(bpmA: Double, bpmB: Double, master: Double, seconds: Double) throws -> [Int] {
        let engine = try Self.engine()
        let length = seconds * 1.2 + 5
        engine.install(Self.audio(DeckSound.clicks(bpm: bpmA, seconds: length), DeckSound.silence(seconds: length)), on: .a)
        engine.install(Self.audio(DeckSound.silence(seconds: length), DeckSound.clicks(bpm: bpmB, seconds: length)), on: .b)
        engine.setRate(MixMath.rate(trackBPM: bpmA, masterBPM: master), for: .a)
        engine.setRate(MixMath.rate(trackBPM: bpmB, masterBPM: master), for: .b)
        engine.start(a: 0, b: 0)
        let out = try engine.renderOffline(seconds: seconds)
        let beat = 60 / master * 44_100
        let left = DeckSound.peaks(out.left, every: beat), right = DeckSound.peaks(out.right, every: beat)
        #expect(left.count >= Int(seconds * master / 60) - 3)
        #expect(left.count == right.count)
        return zip(left, right).map { $1 - $0 }
    }

    @Test func tempoMatchedClicksStayTogether() throws {
        // 128 e 120 BPM casados em 124, por um minuto: nenhuma batida a mais de 5 ms da outra.
        let gaps = try Self.gaps(bpmA: 128, bpmB: 120, master: 124, seconds: 60)
        #expect((gaps.map { abs($0) }.max() ?? 9_999) < 221)
        // E não vão se afastando: o fim do minuto está como o começo.
        let early = gaps.prefix(10).reduce(0, +) / 10, late = gaps.suffix(10).reduce(0, +) / 10
        #expect(abs(late - early) < 90)
    }

    @Test func tempoHoldsForAwkwardPairs() throws {
        // Andamentos que a unidade do sistema arredonda, cada um para um lado.
        for (first, second, master) in [(122.0, 126.0, 124.0), (140.0, 124.0, 132.0), (100.0, 110.0, 105.0), (126.0, 124.0, 124.0)] {
            let gaps = try Self.gaps(bpmA: first, bpmB: second, master: master, seconds: 45)
            #expect((gaps.map { abs($0) }.max() ?? 9_999) < 221, "\(first) e \(second) em \(master)")
            let early = gaps.prefix(10).reduce(0, +) / 10, late = gaps.suffix(10).reduce(0, +) / 10
            #expect(abs(late - early) < 90, "\(first) e \(second) em \(master)")
        }
    }

    @Test func halfTempoPartnerLandsOnEveryOtherBeat() throws {
        // Uma faixa de 87 BPM acompanha uma de 174 sem mudar de andamento: cada batida dela cai numa batida
        // da outra, de duas em duas.
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.clicks(bpm: 174, seconds: 80), DeckSound.silence(seconds: 80)), on: .a)
        engine.install(Self.audio(DeckSound.silence(seconds: 80), DeckSound.clicks(bpm: 87, seconds: 80)), on: .b)
        engine.setRate(MixMath.rate(trackBPM: 174, masterBPM: 174), for: .a)
        engine.setRate(MixMath.rate(trackBPM: 87, masterBPM: 174), for: .b)
        #expect(engine.rate(.b) == 1)
        engine.start(a: 0, b: 0)
        let out = try engine.renderOffline(seconds: 60)
        let beat = 60 / 174.0 * 44_100
        let fast = DeckSound.peaks(out.left, every: beat), slow = DeckSound.peaks(out.right, every: 2 * beat)
        #expect(slow.count > 80)
        #expect(fast.count > 2 * slow.count - 4)
        let gaps = slow.map { peak in fast.map { abs($0 - peak) }.min() ?? 9_999 }
        #expect((gaps.max() ?? 9_999) < 221)
    }

    @Test func bridgeHandsOutFixedCyclesInAnySize() {
        // A saída de som pede pedaços de tamanhos variados; por dentro, o som é sempre feito de 512 em 512.
        var produced = 0
        let bridge = DeckBridge { left, right in
            for index in 0..<DeckBridge.blockSize {
                left[index] = Float(produced + index)
                right[index] = -Float(produced + index)
            }
            produced += DeckBridge.blockSize
            return true
        }
        var gotLeft: [Float] = [], gotRight: [Float] = []
        for size in [471, 470, 1, 441, 1_024, 37, 512, 2_000] {
            var left = [Float](repeating: 9, count: size), right = [Float](repeating: 9, count: size)
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in bridge.pull(frames: size, left: l.baseAddress!, right: r.baseAddress) }
            }
            gotLeft += left
            gotRight += right
        }
        #expect(gotLeft == (0..<gotLeft.count).map { Float($0) })
        #expect(gotRight == (0..<gotRight.count).map { -Float($0) })
        // Só produz o que é preciso: nunca mais de um ciclo adiantado.
        #expect(produced - gotLeft.count < DeckBridge.blockSize)
        // Se a produção falha, sai silêncio em vez de lixo.
        let broken = DeckBridge { left, _ in
            left[0] = 7
            return false
        }
        var out = [Float](repeating: 9, count: 600)
        out.withUnsafeMutableBufferPointer { broken.pull(frames: 600, left: $0.baseAddress!, right: nil) }
        #expect(out.allSatisfy { $0 == 0 })
    }

    @Test func exactTempoIsHeldOverTime() throws {
        // 1,04 é um andamento que a unidade do sistema arredonda para 1,039: sem o ajuste fino, em um minuto
        // as batidas chegariam 45 ms atrasadas.
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.clicks(bpm: 120, seconds: 80)), on: .a)
        engine.setRate(1.04, for: .a)
        engine.play(.a)
        let out = try engine.renderOffline(seconds: 60).left
        let beat = 22_050 / 1.04
        let peaks = DeckSound.peaks(out, every: beat)
        #expect(peaks.count > 120)
        let delays = peaks.enumerated().map { Double($1) - Double($0) * beat }
        let early = delays.prefix(10).reduce(0, +) / 10, late = delays.suffix(10).reduce(0, +) / 10
        #expect(abs(late - early) < 90)
    }

    @Test func changingTheTempoWhilePlayingKeepsTheDecksTogether() throws {
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.clicks(bpm: 128, seconds: 90), DeckSound.silence(seconds: 90)), on: .a)
        engine.install(Self.audio(DeckSound.silence(seconds: 90), DeckSound.clicks(bpm: 120, seconds: 90)), on: .b)
        engine.setRate(124.0 / 128, for: .a)
        engine.setRate(124.0 / 120, for: .b)
        engine.start(a: 0, b: 0)
        _ = try engine.renderOffline(seconds: 10)
        // O dono muda o BPM mestre de 124 para 126 com as duas tocando.
        engine.setRate(126.0 / 128, for: .a)
        engine.setRate(126.0 / 120, for: .b)
        _ = try engine.renderOffline(seconds: 5)
        let out = try engine.renderOffline(seconds: 30)
        let beat = 60 / 126.0 * 44_100
        let left = DeckSound.peaks(out.left, every: beat), right = DeckSound.peaks(out.right, every: beat)
        #expect(left.count > 55)
        #expect(left.count == right.count)
        #expect((zip(left, right).map { abs($1 - $0) }.max() ?? 9_999) < 221)
    }

    @Test func semitonesChangeThePitchNotTheTempo() throws {
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.sine(440, seconds: 2)), on: .a)
        engine.setSemitones(12, for: .a)
        engine.play(.a)
        let out = try engine.renderOffline(seconds: 3)
        #expect(abs(DeckSound.frequency(out.left[22_050..<66_150]) - 880) < 20)
        // A duração é a mesma: o som acaba perto dos 2 segundos.
        let lastLoud = out.left.lastIndex { abs($0) > 0.05 } ?? 0
        #expect(abs(Double(lastLoud) / 44_100 - 2.09) < 0.15)
        engine.refresh()
        #expect(!engine.isPlaying(.a))
    }

    @Test func reportedTimeFollowsWhatIsHeard() throws {
        // Um estalo em 2 s exatos. Quando ele sai no alto-falante, o tempo mostrado tem de estar em 2 s.
        let engine = try Self.engine()
        var samples = DeckSound.silence(seconds: 5)
        for index in 0..<441 { samples[88_200 + index] = 0.8 }
        engine.install(Self.audio(samples), on: .a)
        engine.setRate(1.05, for: .a)
        engine.play(.a)
        var heardAt: Double?
        var rendered = 0
        while heardAt == nil, rendered < 44_100 * 4 {
            let block = try engine.renderOffline(seconds: 0.01)
            rendered += block.left.count
            if block.left.contains(where: { abs($0) > 0.2 }) {
                engine.refresh()
                heardAt = engine.time(.a)
            }
        }
        #expect(abs(try #require(heardAt) - 2) < 0.03)
        // Parado, o tempo mostrado é o ponto de onde vai continuar.
        engine.pause(.a)
        #expect(engine.time(.a) == engine.inputTime(.a))
    }

    // MARK: - Loop

    @Test func loopRepeatsTheRegionWithoutAGap() throws {
        let engine = try Self.engine()
        let ramp = DeckSound.ramp(seconds: 3).map { $0 + 0.1 }
        engine.install(Self.audio(ramp), on: .a)
        engine.seek(.a, to: 0.5)
        engine.setLoop(0.5...0.75, for: .a)
        #expect(engine.loop(.a) == 0.5...0.75)
        engine.play(.a)
        let out = try engine.renderOffline(seconds: 1)
        let expected = (0..<out.left.count).map { ramp[22_050 + $0 % 11_025] }
        #expect(Self.matches(out.left, expected, lag: try Self.heard(out.left).lag))
        engine.refresh()
        #expect((0.5..<0.75).contains(engine.time(.a)))
        #expect((0.5..<0.75).contains(engine.inputTime(.a)))
    }

    @Test func leavingTheLoopCarriesOn() throws {
        let engine = try Self.engine()
        let ramp = DeckSound.ramp(seconds: 3).map { $0 + 0.1 }
        engine.install(Self.audio(ramp), on: .a)
        engine.setLoop(0...0.25, for: .a)
        engine.play(.a)
        let looped = try engine.renderOffline(frames: 512 * 52)
        let lag = try Self.heard(looped.left).lag
        engine.refresh()
        let start = Int((engine.inputTime(.a) * 44_100).rounded())
        engine.setLoop(nil, for: .a)
        #expect(engine.loop(.a) == nil)
        let out = try engine.renderOffline(seconds: 0.5)
        // Primeiro sai o que já estava a caminho; depois a faixa segue em frente, passando do fim do trecho.
        #expect(Self.matches(out.left, Array(ramp[start...]), lag: lag))
        engine.refresh()
        #expect(engine.time(.a) > 0.25)
    }

    @Test func loopTurnedOnLateStillLands() throws {
        // O loop é ligado quando a leitura já passou do fim do trecho (o som ainda está dentro dele):
        // a leitura volta para dentro do trecho, no mesmo ponto da batida.
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.ramp(seconds: 3)), on: .a)
        engine.seek(.a, to: 1.1)
        engine.play(.a)
        _ = try engine.renderOffline(seconds: 0.01)
        engine.setLoop(0.5...1.0, for: .a)
        _ = try engine.renderOffline(seconds: 0.1)
        engine.refresh()
        #expect((0.5..<1.0).contains(engine.inputTime(.a)))
    }

    @Test func loopStaysInTimeWithTheOtherDeck() throws {
        // O deck A repete 4 batidas enquanto o deck B segue: as batidas continuam caindo juntas.
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.clicks(bpm: 128, seconds: 60), DeckSound.silence(seconds: 60)), on: .a)
        engine.install(Self.audio(DeckSound.silence(seconds: 60), DeckSound.clicks(bpm: 120, seconds: 60)), on: .b)
        engine.setRate(124.0 / 128, for: .a)
        engine.setRate(124.0 / 120, for: .b)
        engine.start(a: 0, b: 0)
        let tempo = TempoResult(bpm: 128, firstBeat: 0, confidence: 1)
        engine.setLoop(MixMath.loopRange(at: 0, beats: 4, tempo: tempo, duration: 60), for: .a)
        let out = try engine.renderOffline(seconds: 30)
        let beat = 60 / 124.0 * 44_100
        let left = DeckSound.peaks(out.left, every: beat), right = DeckSound.peaks(out.right, every: beat)
        #expect(left.count > 55)
        #expect(left.count == right.count)
        #expect((zip(left, right).map { abs($1 - $0) }.max() ?? 9_999) < 221)
        engine.refresh()
        #expect(engine.inputTime(.a) < 1.9)             // o deck A ficou dentro das 4 batidas (1,875 s)
        #expect(engine.inputTime(.b) > 25)
    }

    @Test func linkedSeekFollowsTheOtherDeck() throws {
        // O deck B é mandado para "10 s quando o A estiver em 2 s", mas o pedido só chega quando o A já andou:
        // o B tem de entrar onde corresponde ao lugar em que o A está de verdade.
        let engine = try Self.engine()
        engine.install(Self.audio(DeckSound.ramp(seconds: 30)), on: .a)
        engine.install(Self.audio(DeckSound.ramp(seconds: 30)), on: .b)
        engine.setRate(124.0 / 128, for: .a)
        engine.setRate(124.0 / 120, for: .b)
        let ratio = engine.rate(.b) / engine.rate(.a)
        engine.start(a: 2, b: nil)
        _ = try engine.renderOffline(frames: 512 * 100)        // o A anda mais de um segundo
        engine.seek(.b, to: 10, whenOtherAt: 2, ratio: ratio, play: true)
        _ = try engine.renderOffline(frames: 512 * 40)
        engine.refresh()
        #expect(engine.isPlaying(.b))
        let expected = 10 + (engine.inputTime(.a) - 2) * ratio
        #expect(abs(engine.inputTime(.b) - expected) < 0.0005)
        // Com o motor parado (nada tocando), vale o ponto pedido.
        let still = DeckEngine()
        still.install(Self.audio(DeckSound.ramp(seconds: 30)), on: .a)
        still.install(Self.audio(DeckSound.ramp(seconds: 30)), on: .b)
        still.seek(.a, to: 2)
        still.seek(.b, to: 10, whenOtherAt: 2, ratio: 1.5, play: false)
        #expect(still.time(.b) == 10)
        #expect(!still.isPlaying(.b))
    }

    @Test func seekingOutsideTheLoopTurnsItOff() throws {
        let engine = DeckEngine(offline: true)
        engine.install(Self.audio(DeckSound.ramp(seconds: 3)), on: .a)
        engine.setLoop(0.5...1.0, for: .a)
        engine.seek(.a, to: 0.7)
        #expect(engine.loop(.a) == 0.5...1.0)
        engine.seek(.a, to: 2)
        #expect(engine.loop(.a) == nil)
        // Trecho impossível (além do fim) não vira loop.
        engine.setLoop(2.5...3.5, for: .a)
        #expect(engine.loop(.a) == nil)
    }

    // MARK: - Casos de borda

    @Test func emptyDeckDoesNothing() throws {
        let engine = try Self.engine()
        engine.play(.a)
        engine.seek(.a, to: 10)
        engine.setLoop(1...2, for: .a)
        engine.setSemitones(40, for: .a)
        engine.setRate(Double.nan, for: .a)
        #expect(engine.rate(.a) == 1)
        #expect(engine.time(.a) == 0)
        #expect(!engine.isPlaying(.a))
        #expect(engine.duration(.a) == 0)
        #expect(engine.loop(.a) == nil)
        #expect(try engine.renderOffline(seconds: 0.1).left.allSatisfy { $0 == 0 })
        // Só o deck B carregado: "começar os dois" toca o que existe.
        let ramp = DeckSound.ramp(seconds: 1).map { $0 + 0.1 }
        engine.install(Self.audio(ramp), on: .b)
        engine.start(a: 0, b: 0)
        let out = try engine.renderOffline(seconds: 0.2)
        #expect(Self.matches(out.left, ramp, lag: try Self.heard(out.left).lag))
        engine.refresh()
        #expect(!engine.isPlaying(.a) && engine.isPlaying(.b))
        engine.pauseAll()
        _ = try engine.renderOffline(seconds: 0.05)
        engine.refresh()
        #expect(!engine.isPlaying(.b))
    }

    @Test func commandsWorkBeforeTheEngineStarts() throws {
        // Motor de verdade (alto-falante), mas nunca posto para tocar: nada soa.
        let engine = DeckEngine()
        engine.install(Self.audio(DeckSound.ramp(seconds: 3)), on: .a)
        #expect(engine.duration(.a) == 3)
        engine.seek(.a, to: 1.25)
        engine.refresh()
        #expect(engine.time(.a) == 1.25)
        engine.setLoop(1...2, for: .a)
        #expect(engine.loop(.a) == 1...2)
        engine.seek(.a, to: 99)
        #expect(engine.time(.a) == 3)
        #expect(engine.loop(.a) == nil)
        #expect(!engine.isPlaying(.a))
        #expect(throws: (any Error).self) { try engine.renderOffline(seconds: 0.1) }
        engine.install(nil, on: .a)
        #expect(engine.duration(.a) == 0)
        #expect(engine.time(.a) == 0)
    }

    @Test func replacingAudioWhilePlayingSwitchesCleanly() throws {
        let engine = try Self.engine()
        weak var old: DeckAudio?
        do {
            let first = Self.audio(DeckSound.ramp(seconds: 2).map { $0 + 0.1 })
            old = first
            engine.install(first, on: .a)
        }
        engine.play(.a)
        let lag = try Self.heard(try engine.renderOffline(seconds: 0.2).left).lag
        let next = DeckSound.ramp(seconds: 1).map { 0.9 - $0 / 2 }
        engine.install(Self.audio(next), on: .a)
        #expect(engine.time(.a) == 0)
        #expect(!engine.isPlaying(.a))
        #expect(engine.duration(.a) == 1)
        // A faixa nova entra parada, do começo: depois do que já estava a caminho, silêncio.
        #expect(try engine.renderOffline(seconds: 0.3).left[(lag + 600)...].allSatisfy { $0 == 0 })
        // A antiga é solta depois que a linha de áudio a larga.
        engine.refresh()
        #expect(old == nil)
        engine.play(.a)
        let out = try engine.renderOffline(seconds: 0.2)
        #expect(Self.matches(out.left, next, lag: try Self.heard(out.left).lag))
    }
}
