import ClaveStems
import Foundation
import Testing

/// Um modelo de mentira: cada fonte é o trecho de entrada vezes um número.
final class MaskModel: StemModel {
    let masks: [Float]          // bateria, baixo, outros, voz
    var calls = 0
    var failure: Error?

    init(drums: Float, bass: Float, other: Float, voice: Float) {
        masks = [drums, bass, other, voice]
    }

    func predict(spec: UnsafePointer<Float>, stems: UnsafeMutablePointer<Float>) throws {
        calls += 1
        if let failure { throw failure }
        let plane = StemTransform.bins * StemSeparator.frames
        for source in 0..<4 {
            for part in 0..<4 {         // canal × (real, imaginária)
                let target = stems + (source * 4 + part) * plane
                let origin = spec + part * plane
                for index in 0..<plane { target[index] = origin[index] * masks[source] }
            }
        }
    }
}

struct StemSeparatorTests {
    struct Broken: Error {}

    static func mean(_ left: [Float], _ right: [Float]) -> Double {
        var sum = 0.0
        for index in left.indices { sum += Double(left[index] + right[index]) / 2 }
        return left.isEmpty ? 0 : sum / Double(left.count)
    }

    /// Quanto o plano se afasta de `mask × (faixa − média)`, em unidades de 16 bits.
    static func worstError(_ stems: StemSet, _ kind: StemKind, mask: Float, left: [Float], right: [Float]) -> Float {
        let mean = Float(Self.mean(left, right))
        var worst: Float = 0
        for (channel, samples) in [left, right].enumerated() {
            let plane = stems.plane(kind, channel: channel)
            for index in samples.indices {
                let expected = max(-1, min(1, mask * (samples[index] - mean))) * StemSet.scale
                worst = max(worst, abs(Float(plane[index]) - expected))
            }
        }
        return worst
    }

    @Test func partsAreTheMixTimesEachMask() throws {
        let count = 882_000         // 20 s: três trechos, com emendas em 363 825 e 727 650
        let left = stemNoise(count, seed: 3), right = stemNoise(count, seed: 11, amplitude: 0.3)
        let model = MaskModel(drums: 0.1, bass: 0.2, other: 0.3, voice: 0.4)
        let stems = try StemSeparator.separate(left: left, right: right, frames: count, model: model)
        #expect(stems.frames == count)
        #expect(model.calls == 3)
        #expect(Self.worstError(stems, .voice, mask: 0.4, left: left, right: right) <= 3)
        #expect(Self.worstError(stems, .bass, mask: 0.2, left: left, right: right) <= 3)
        #expect(Self.worstError(stems, .drums, mask: 0.1, left: left, right: right) <= 3)
    }

    @Test func shortTrackStillSeparates() throws {
        let left = stemNoise(500, seed: 5), right = stemNoise(500, seed: 6)
        let model = MaskModel(drums: 0.5, bass: 0.25, other: 0, voice: 0.25)
        let stems = try StemSeparator.separate(left: left, right: right, frames: 500, model: model)
        #expect(stems.frames == 500)
        #expect(Self.worstError(stems, .drums, mask: 0.5, left: left, right: right) <= 3)
    }

    @Test func silenceSkipsTheModel() throws {
        let zeros = [Float](repeating: 0, count: 50_000)
        let model = MaskModel(drums: 1, bass: 1, other: 1, voice: 1)
        let stems = try StemSeparator.separate(left: zeros, right: zeros, frames: zeros.count, model: model)
        #expect(model.calls == 0)
        #expect(stems.frames == zeros.count)
        for kind in StemSet.stored {
            for channel in 0..<2 {
                let plane = stems.plane(kind, channel: channel)
                #expect((0..<zeros.count).allSatisfy { plane[$0] == 0 })
            }
        }
        let empty = try StemSeparator.separate(left: zeros, right: zeros, frames: 0, model: model)
        #expect(empty.frames == 0)
    }

    @Test func loudPartsAreClipped() throws {
        let count = 30_000
        let left = (0..<count).map { $0 % 2 == 0 ? Float(0.9) : Float(-0.9) }
        let model = MaskModel(drums: 3, bass: 0, other: 0, voice: 0)
        let stems = try StemSeparator.separate(left: left, right: left, frames: count, model: model)
        let plane = stems.plane(.drums, channel: 0)
        // Longe das pontas o valor passaria de 2,5: fica preso no máximo, com o sinal certo.
        #expect(plane[10_000] == 32_767)
        #expect(plane[10_001] == -32_767)
    }

    @Test func progressRisesToOne() throws {
        let count = 1_000_000
        let left = stemNoise(count, seed: 8)
        var seen: [Double] = []
        _ = try StemSeparator.separate(
            left: left, right: left, frames: count, model: MaskModel(drums: 0, bass: 0, other: 0, voice: 1),
            progress: { seen.append($0) })
        #expect(seen.count == 3)
        #expect(seen == seen.sorted())
        #expect(seen.last == 1)
    }

    @Test func stopsWhenCancelled() {
        let count = 2_646_000       // 60 s
        let left = stemNoise(count, seed: 9)
        let model = MaskModel(drums: 0, bass: 0, other: 0, voice: 1)
        #expect(throws: StemSeparator.Failure.cancelled) {
            _ = try StemSeparator.separate(left: left, right: left, frames: count, model: model, isCancelled: { model.calls >= 1 })
        }
        #expect(model.calls == 1)
    }

    @Test func modelErrorsComeOut() {
        let left = stemNoise(4_000, seed: 2)
        let model = MaskModel(drums: 0, bass: 0, other: 0, voice: 1)
        model.failure = Broken()
        do {
            _ = try StemSeparator.separate(left: left, right: left, frames: left.count, model: model)
            Issue.record("devia ter falhado")
        } catch let failure as StemSeparator.Failure {
            guard case .model = failure else { Issue.record("falha errada: \(failure)"); return }
        } catch {
            Issue.record("erro de outro tipo: \(error)")
        }
    }

    @Test func weightsAreATriangle() {
        #expect(StemSeparator.weight(0) > 0)
        #expect(StemSeparator.weight(242_549) == 1)
        #expect(StemSeparator.weight(242_550) == 1)
        #expect(StemSeparator.weight(485_099) == StemSeparator.weight(0))
        #expect(StemSeparator.weight(100_000) == StemSeparator.weight(485_099 - 100_000))
        #expect(StemSeparator.weight(100_000) < StemSeparator.weight(200_000))
    }

    @Test func kindsHaveTheirNames() {
        #expect(StemKind.allCases.map(\.label) == ["Voz", "Melodia", "Baixo", "Bateria"])
        #expect(StemKind.allCases.map(\.fileTag) == ["voz", "melodia", "baixo", "bateria"])
    }
}
