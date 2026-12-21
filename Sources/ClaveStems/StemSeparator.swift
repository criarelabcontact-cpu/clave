import Accelerate
import Foundation

/// Separa uma faixa inteira em voz, baixo e bateria, um trecho de 11 s por vez.
///
/// O modelo só vê trechos de tamanho fixo. A faixa é cortada em trechos que se sobrepõem em um quarto, cada
/// um passa pela transformada e pelo modelo, e os resultados são emendados com um peso em triângulo (o meio
/// de cada trecho vale mais que as pontas), como no programa de referência do modelo.
public enum StemSeparator {
    /// Amostras de um trecho: 11 s a 44,1 kHz.
    public static let segment = 485_100
    /// De quanto em quanto começa um trecho novo: três quartos do trecho.
    public static let stride = 363_825
    /// O trecho com os zeros que o modelo pede no fim, para a transformada ter 476 quadros.
    public static let paddedSegment = 486_400
    public static let frames = 476

    public enum Failure: Error, Equatable {
        case cancelled
        case model(String)
    }

    /// A posição de cada fonte na saída do modelo.
    private static let modelSource: [StemKind: Int] = [.drums: 0, .bass: 1, .voice: 3]

    /// O peso de uma amostra do trecho na emenda: sobe até o meio e desce igual.
    public static func weight(_ index: Int) -> Float {
        let half = segment / 2
        return Float(index < half ? index + 1 : segment - index) / Float(half)
    }

    /// Demora (cerca de 1 s por trecho com o modelo de verdade): chame fora da linha principal.
    /// `progress` recebe de 0 a 1; `isCancelled` é consultado antes de cada trecho.
    public static func separate(
        left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames count: Int, model: StemModel,
        progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }
    ) throws -> StemSet {
        let result = StemSet(frames: count)
        guard count > 0 else { return result }

        // O modelo foi treinado com a faixa centrada e com o volume normalizado: média e desvio do sinal
        // mono (a média dos dois canais), somados em pedaços para não perder precisão.
        let piece = 65_536
        let mono = UnsafeMutablePointer<Float>.allocate(capacity: piece)
        defer { mono.deallocate() }
        var half: Float = 0.5
        var sum = 0.0, squares = 0.0
        var start = 0
        while start < count {
            let length = min(piece, count - start)
            vDSP_vasm(left + start, 1, right + start, 1, &half, mono, 1, vDSP_Length(length))
            var part: Float = 0, partSquares: Float = 0
            vDSP_sve(mono, 1, &part, vDSP_Length(length))
            vDSP_svesq(mono, 1, &partSquares, vDSP_Length(length))
            sum += Double(part)
            squares += Double(partSquares)
            start += length
        }
        let mean = sum / Double(count)
        let deviation = max(0, squares / Double(count) - mean * mean).squareRoot()
        // Faixa sem som: não há o que separar.
        guard deviation.isFinite, deviation > 1e-8, mean.isFinite else { return result }
        let center = Float(mean), spread = Float(deviation)

        let plane = StemTransform.bins * Self.frames
        let transform = StemTransform()
        let spec = UnsafeMutablePointer<Float>.allocate(capacity: 4 * plane)
        let stems = UnsafeMutablePointer<Float>.allocate(capacity: 16 * plane)
        let input = UnsafeMutablePointer<Float>.allocate(capacity: paddedSegment)
        let output = UnsafeMutablePointer<Float>.allocate(capacity: paddedSegment)
        // A soma das emendas de um trecho: seis planos (parte × canal) e o peso somado de cada amostra.
        let window = UnsafeMutablePointer<Float>.allocate(capacity: 6 * segment)
        let weights = UnsafeMutablePointer<Float>.allocate(capacity: segment)
        // O triângulo de pesos de um trecho, calculado uma vez.
        let triangle = UnsafeMutablePointer<Float>.allocate(capacity: segment)
        let ready16 = UnsafeMutablePointer<Float>.allocate(capacity: segment)
        window.initialize(repeating: 0, count: 6 * segment)
        weights.initialize(repeating: 0, count: segment)
        for index in 0..<segment { triangle[index] = weight(index) }
        defer {
            spec.deallocate()
            stems.deallocate()
            input.deallocate()
            output.deallocate()
            window.deallocate()
            weights.deallocate()
            triangle.deallocate()
            ready16.deallocate()
        }
        var gain = 1 / spread, shift = -center / spread
        var toSixteen = spread * StemSet.scale
        var low = -StemSet.scale, high = StemSet.scale

        let offsets = Array(Swift.stride(from: 0, to: count, by: stride))
        for (number, offset) in offsets.enumerated() {
            if isCancelled() { throw Failure.cancelled }
            let length = min(segment, count - offset)

            for (channel, samples) in [left, right].enumerated() {
                vDSP_vsmsa(samples + offset, 1, &gain, &shift, input, 1, vDSP_Length(length))
                (input + length).update(repeating: 0, count: paddedSegment - length)
                transform.forward(
                    input, count: paddedSegment, real: spec + (channel * 2) * plane, imag: spec + (channel * 2 + 1) * plane)
            }
            do {
                try model.predict(spec: spec, stems: stems)
            } catch {
                throw Failure.model(String(describing: error))
            }
            for (slot, kind) in StemSet.stored.enumerated() {
                guard let source = modelSource[kind] else { continue }
                for channel in 0..<2 {
                    let base = stems + ((source * 2 + channel) * 2) * plane
                    transform.inverse(real: base, imag: base + plane, frames: Self.frames, into: output)
                    let target = window + (slot * 2 + channel) * segment
                    vDSP_vma(output, 1, triangle, 1, target, 1, target, 1, vDSP_Length(length))
                }
            }
            vDSP_vadd(weights, 1, triangle, 1, weights, 1, vDSP_Length(length))

            // O que nenhum trecho futuro alcança está pronto: vira 16 bits e sai da janela.
            let isLast = number == offsets.count - 1
            let ready = isLast ? length : min(stride, length)
            for slot in 0..<StemSet.stored.count {
                for channel in 0..<2 {
                    let source = window + (slot * 2 + channel) * segment
                    let destination = result.plane(StemSet.stored[slot], channel: channel) + offset
                    // A média da faixa (um deslocamento fixo, sem som) não é devolvida a nenhuma parte.
                    vDSP_vdiv(weights, 1, source, 1, ready16, 1, vDSP_Length(ready))
                    vDSP_vsmul(ready16, 1, &toSixteen, ready16, 1, vDSP_Length(ready))
                    var total: Float = 0
                    vDSP_sve(ready16, 1, &total, vDSP_Length(ready))
                    if !total.isFinite {
                        // O modelo devolveu um valor impossível em algum ponto: ali fica silêncio.
                        for index in 0..<ready where !ready16[index].isFinite { ready16[index] = 0 }
                    }
                    vDSP_vclip(ready16, 1, &low, &high, ready16, 1, vDSP_Length(ready))
                    vDSP_vfixr16(ready16, 1, destination, 1, vDSP_Length(ready))
                    if !isLast {
                        source.update(from: source + stride, count: segment - stride)
                        (source + (segment - stride)).update(repeating: 0, count: stride)
                    }
                }
            }
            if !isLast {
                weights.update(from: weights + stride, count: segment - stride)
                (weights + (segment - stride)).update(repeating: 0, count: stride)
            }
            progress(Double(number + 1) / Double(offsets.count))
        }
        return result
    }
}
