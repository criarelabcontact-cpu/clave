import ClaveEngine
import ClaveStems
import Foundation
import Testing
@testable import ClaveApp

/// Uma faixa de teste feita de quatro partes conhecidas, e os stems dela montados à mão.
struct StemFixture {
    let voice: [Float], bass: [Float], drums: [Float], melody: [Float]
    let mix: [Float]
    let audio: DeckAudio
    let stems: StemSet

    /// Cossenos (começam fora do zero, para o começo do som ser fácil de achar) e ruído.
    init(seconds: Double = 6) {
        let count = Int(seconds * 44_100)
        func tone(_ frequency: Double, _ amplitude: Float) -> [Float] {
            (0..<count).map { amplitude * Float(cos(2 * Double.pi * frequency * Double($0) / 44_100)) }
        }
        var state: UInt32 = 99
        voice = tone(440, 0.2)
        bass = tone(80, 0.2)
        drums = (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return (Float(state >> 8) / Float(1 << 24) - 0.5) * 0.2
        }
        melody = tone(1_000, 0.2)
        var sum = [Float](repeating: 0, count: count)
        for index in 0..<count { sum[index] = voice[index] + bass[index] + drums[index] + melody[index] }
        mix = sum
        audio = DeckAudio(left: sum, right: sum)
        stems = StemSet(frames: count)
        for (kind, samples) in [(StemKind.voice, voice), (.bass, bass), (.drums, drums)] {
            for channel in 0..<2 {
                let plane = stems.plane(kind, channel: channel)
                for index in 0..<count { plane[index] = Int16((samples[index] * StemSet.scale).rounded()) }
            }
        }
    }

    /// O tamanho do componente de `frequency` Hz num pedaço de som.
    static func level(_ samples: ArraySlice<Float>, at frequency: Double) -> Double {
        var re = 0.0, im = 0.0
        for (offset, value) in samples.enumerated() {
            let angle = 2 * Double.pi * frequency * Double(offset) / 44_100
            re += Double(value) * cos(angle)
            im += Double(value) * sin(angle)
        }
        return 2 * (re * re + im * im).squareRoot() / Double(samples.count)
    }
}

@MainActor
struct DeckStemsTests {
    @Test func allLevelsUpIsTheOriginalTrack() throws {
        let fixture = StemFixture()
        let plain = try DeckEngineTests.engine()
        plain.install(fixture.audio, on: .a)
        plain.play(.a)
        let expected = try plain.renderOffline(seconds: 1)

        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        #expect(engine.setStems(fixture.stems, for: .a))
        #expect(engine.stems(.a) === fixture.stems)
        #expect(engine.stemGains(.a) == [1, 1, 1, 1])
        engine.play(.a)
        let got = try engine.renderOffline(seconds: 1)
        #expect(got.left == expected.left)
        #expect(got.right == expected.right)
        #expect(got.left.contains { $0 != 0 })
    }

    @Test func onlyTheVoiceLeavesTheVoice() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([1, 0, 0, 0], for: .a)
        #expect(engine.stemGains(.a) == [1, 0, 0, 0])
        engine.play(.a)
        let output = try engine.renderOffline(seconds: 1)
        let heard = try DeckEngineTests.heard(output.left)
        // Com o deck parado quando os níveis mudaram, eles já valem desde o primeiro quadro.
        let worst = zip(heard.samples, fixture.voice).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 0.002)
        #expect(output.right == output.left)
    }

    @Test func eachPartCanPlayAlone() throws {
        let fixture = StemFixture()
        for (gains, expected) in [([0.0, 1, 0, 0], fixture.melody), ([0, 0, 1, 0], fixture.bass), ([0, 0, 0, 1], fixture.drums)] {
            let engine = try DeckEngineTests.engine()
            engine.install(fixture.audio, on: .a)
            engine.setStems(fixture.stems, for: .a)
            engine.setStemGains(gains, for: .a)
            engine.play(.a)
            let heard = try DeckEngineTests.heard(try engine.renderOffline(seconds: 0.5).left)
            let worst = zip(heard.samples, expected).map { abs($0 - $1) }.max() ?? 1
            #expect(worst < 0.002, "níveis \(gains)")
        }
    }

    @Test func withoutTheVoiceRemovesIt() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([0, 1, 1, 1], for: .a)
        engine.play(.a)
        let output = try engine.renderOffline(seconds: 1.5).left
        let lag = try DeckEngineTests.heard(output).lag
        let piece = output[(lag + 4_410)..<(lag + 4_410 + 44_100)]
        let whole = fixture.mix[4_410..<(4_410 + 44_100)]
        let voiceBefore = StemFixture.level(whole, at: 440), voiceAfter = StemFixture.level(piece, at: 440)
        #expect(voiceBefore > 0.19)
        #expect(20 * log10(voiceAfter / voiceBefore) < -40)
        #expect(abs(StemFixture.level(piece, at: 1_000) - StemFixture.level(whole, at: 1_000)) < 0.002)
        #expect(abs(StemFixture.level(piece, at: 80) - StemFixture.level(whole, at: 80)) < 0.002)
    }

    @Test func halfLevelHalvesThePart() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([0.5, 1, 1, 0.25], for: .a)
        engine.play(.a)
        let output = try engine.renderOffline(seconds: 1.5).left
        let lag = try DeckEngineTests.heard(output).lag
        let piece = output[(lag + 4_410)..<(lag + 4_410 + 44_100)]
        #expect(abs(StemFixture.level(piece, at: 440) - 0.1) < 0.003)
        #expect(abs(StemFixture.level(piece, at: 1_000) - 0.2) < 0.003)
    }

    @Test func levelChangesDoNotClick() throws {
        // Uma "voz" parada em 0,5 e mais nada: tirar a voz de uma vez daria um degrau de 0,5.
        let count = 4 * 44_100
        let steady = [Float](repeating: 0.5, count: count)
        let audio = DeckAudio(left: steady, right: steady)
        let stems = StemSet(frames: count)
        for channel in 0..<2 {
            let plane = stems.plane(.voice, channel: channel)
            for index in 0..<count { plane[index] = Int16((0.5 * StemSet.scale).rounded()) }
        }
        let engine = try DeckEngineTests.engine()
        engine.install(audio, on: .a)
        engine.setStems(stems, for: .a)
        engine.play(.a)
        let before = try engine.renderOffline(seconds: 0.5).left
        #expect(abs((before.last ?? 0) - 0.5) < 0.001)
        engine.setStemGains([0, 1, 1, 1], for: .a)
        let during = try engine.renderOffline(seconds: 0.5).left
        var biggestStep: Float = 0
        var previous = before.last ?? 0
        for value in during {
            biggestStep = max(biggestStep, abs(value - previous))
            previous = value
        }
        #expect(biggestStep < 0.01)
        // E a voz some de fato, em bem menos de meio segundo.
        #expect(abs(during.last ?? 1) < 0.001)
        #expect(abs(during[during.count / 2]) < 0.001)
    }

    @Test func stemsArrivingWhilePlayingComeInSmoothly() throws {
        // Os níveis já estavam fora do cheio quando os stems ficaram prontos, com o deck tocando.
        let count = 4 * 44_100
        let steady = [Float](repeating: 0.5, count: count)
        let stems = StemSet(frames: count)
        for channel in 0..<2 {
            let plane = stems.plane(.voice, channel: channel)
            for index in 0..<count { plane[index] = Int16((0.5 * StemSet.scale).rounded()) }
        }
        let engine = try DeckEngineTests.engine()
        engine.install(DeckAudio(left: steady, right: steady), on: .a)
        engine.setStemGains([0, 1, 1, 1], for: .a)
        engine.play(.a)
        let before = try engine.renderOffline(seconds: 0.5).left
        // Sem stems, os níveis não mudam nada: a faixa toca inteira.
        #expect(abs((before.last ?? 0) - 0.5) < 0.001)
        engine.setStems(stems, for: .a)
        let during = try engine.renderOffline(seconds: 0.5).left
        var biggestStep: Float = 0
        var previous = before.last ?? 0
        for value in during {
            biggestStep = max(biggestStep, abs(value - previous))
            previous = value
        }
        #expect(biggestStep < 0.01)
        #expect(abs(during.last ?? 1) < 0.001)
    }

    @Test func stemsKeepThePosition() throws {
        let fixture = StemFixture()
        let other = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.install(other.audio, on: .b)
        engine.start(a: 0, b: 0.5)
        _ = try engine.renderOffline(frames: 512 * 30)
        engine.refresh()
        let gap = engine.inputTime(.b) - engine.inputTime(.a)
        let start = engine.inputTime(.a)
        #expect(abs(gap - 0.5) < 0.001)

        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([0, 1, 1, 1], for: .a)
        _ = try engine.renderOffline(frames: 512 * 30)
        engine.setStemGains([1, 0.3, 1, 1], for: .a)
        _ = try engine.renderOffline(frames: 512 * 30)
        engine.setStems(nil, for: .a)
        _ = try engine.renderOffline(frames: 512 * 30)
        engine.refresh()
        #expect(engine.isPlaying(.a) && engine.isPlaying(.b))
        #expect(abs((engine.inputTime(.b) - engine.inputTime(.a)) - gap) < 1.0 / 44_100)
        // O deck andou o tempo que passou (90 ciclos de 512 quadros), nem mais nem menos.
        #expect(abs((engine.inputTime(.a) - start) - Double(512 * 90) / 44_100) < 0.001)
        #expect(engine.stems(.a) == nil)
    }

    @Test func aNewTrackDropsTheStems() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([0, 1, 0.5, 1], for: .a)
        let shorter = DeckAudio(left: DeckSound.sine(300, seconds: 1), right: DeckSound.sine(300, seconds: 1))
        engine.install(shorter, on: .a)
        #expect(engine.stems(.a) == nil)
        #expect(engine.stemGains(.a) == [1, 1, 1, 1])
        // E a faixa nova toca inteira, sem ler nada dos stems antigos (que eram mais longos).
        engine.play(.a)
        let output = try engine.renderOffline(seconds: 0.5).left
        let heard = try DeckEngineTests.heard(output)
        #expect(DeckEngineTests.matches(output, DeckSound.sine(300, seconds: 1).dropFirst(1).map { $0 }, lag: heard.lag))
    }

    @Test func stemsOfAnotherLengthAreRefused() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        #expect(!engine.setStems(fixture.stems, for: .a))          // deck vazio
        engine.install(fixture.audio, on: .a)
        #expect(!engine.setStems(StemSet(frames: fixture.audio.frames - 1), for: .a))
        #expect(engine.stems(.a) == nil)
        #expect(engine.setStems(nil, for: .a))
    }

    @Test func levelsStayBetweenZeroAndOne() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([2, -1, Double.nan, 0.5], for: .a)
        #expect(engine.stemGains(.a) == [1, 0, 1, 0.5])
        engine.setStemGains([0.2], for: .a)
        #expect(engine.stemGains(.a) == [0.2, 0, 1, 0.5])
    }

    @Test func worksAtAnotherTempo() throws {
        let fixture = StemFixture()
        let engine = try DeckEngineTests.engine()
        engine.install(fixture.audio, on: .a)
        engine.setStems(fixture.stems, for: .a)
        engine.setStemGains([1, 0, 0, 0], for: .a)
        engine.setRate(1.06, for: .a)
        engine.play(.a)
        let output = try engine.renderOffline(seconds: 2).left
        #expect(!output.contains { !$0.isFinite })
        // Mais rápido, mas no mesmo tom: a voz continua em 440 Hz.
        let piece = output[30_000..<74_100]
        #expect(abs(DeckSound.frequency(piece) - 440) < 3)
        #expect(piece.map { abs($0) }.max() ?? 0 > 0.15)
    }
}
