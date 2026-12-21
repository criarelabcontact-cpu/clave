import Accelerate
import Foundation

/// A transformada que o modelo de stems espera: 4 096 pontos, um quadro a cada 1 024 amostras, janela
/// retangular, o sinal espelhado nas duas pontas e os valores divididos por 64 (a raiz de 4 096).
///
/// É a mesma conta do `stft` com que o modelo foi treinado, e a volta (`inverse`) desfaz a ida exatamente.
/// Os espectros ficam com o tempo por dentro: o valor do bin `b` no quadro `q` está em `[b * quadros + q]`,
/// que é o arranjo em que o modelo recebe e devolve os dados.
///
/// Não é segura para uso por duas linhas ao mesmo tempo: cada uma cria a sua.
public final class StemTransform {
    public static let size = 4_096
    public static let hop = 1_024
    public static let bins = 2_049

    private static let half = size / 2
    /// A raiz de 4 096.
    private static let norm: Float = 64

    private let forwardSetup: vDSP_DFT_Setup
    private let inverseSetup: vDSP_DFT_Setup
    private let window = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let even = UnsafeMutablePointer<Float>.allocate(capacity: half)
    private let odd = UnsafeMutablePointer<Float>.allocate(capacity: half)
    private let outReal = UnsafeMutablePointer<Float>.allocate(capacity: half)
    private let outImag = UnsafeMutablePointer<Float>.allocate(capacity: half)

    public init() {
        forwardSetup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(Self.size), .FORWARD)!
        inverseSetup = vDSP_DFT_zrop_CreateSetup(forwardSetup, vDSP_Length(Self.size), .INVERSE)!
        window.initialize(repeating: 0, count: Self.size)
        for pointer in [even, odd, outReal, outImag] { pointer.initialize(repeating: 0, count: Self.half) }
    }

    deinit {
        vDSP_DFT_DestroySetup(forwardSetup)
        vDSP_DFT_DestroySetup(inverseSetup)
        for pointer in [window, even, odd, outReal, outImag] { pointer.deallocate() }
    }

    /// Quantos quadros tem a transformada de um sinal de `count` amostras (múltiplo de `hop`).
    public static func frameCount(samples count: Int) -> Int {
        1 + max(0, count) / hop
    }

    /// Sinal → espectro. `real` e `imag` recebem `bins × frameCount(samples: count)` valores cada.
    public func forward(
        _ signal: UnsafePointer<Float>, count: Int, real: UnsafeMutablePointer<Float>, imag: UnsafeMutablePointer<Float>
    ) {
        let frames = Self.frameCount(samples: count)
        let half = Self.half
        guard count > 0 else {
            real.update(repeating: 0, count: Self.bins * frames)
            imag.update(repeating: 0, count: Self.bins * frames)
            return
        }
        // O vDSP devolve o dobro da transformada; a divisão por 64 é a normalização do modelo.
        var scale: Float = 0.5 / Self.norm
        let step = vDSP_Stride(frames)
        for frame in 0..<frames {
            let start = frame * Self.hop - half
            if start >= 0, start + Self.size <= count {
                window.update(from: signal + start, count: Self.size)
            } else {
                for offset in 0..<Self.size {
                    var index = start + offset
                    // Fora do sinal, espelha (sem repetir a amostra da ponta).
                    if index < 0 { index = -index }
                    if index >= count { index = 2 * (count - 1) - index }
                    window[offset] = signal[max(0, min(count - 1, index))]
                }
            }
            var split = DSPSplitComplex(realp: even, imagp: odd)
            window.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
            }
            vDSP_DFT_Execute(forwardSetup, even, odd, outReal, outImag)
            // Bins 0…2 047. No arranjo do vDSP, a parte imaginária do bin 0 guarda o último bin (o 2 048).
            vDSP_vsmul(outReal, 1, &scale, real + frame, step, vDSP_Length(half))
            vDSP_vsmul(outImag, 1, &scale, imag + frame, step, vDSP_Length(half))
            imag[frame] = 0
            real[half * frames + frame] = outImag[0] * scale
            imag[half * frames + frame] = 0
        }
    }

    /// Espectro → sinal. `signal` recebe `(frames − 1) × hop` amostras.
    public func inverse(
        real: UnsafePointer<Float>, imag: UnsafePointer<Float>, frames: Int, into signal: UnsafeMutablePointer<Float>
    ) {
        let count = (frames - 1) * Self.hop
        guard count > 0 else { return }
        let half = Self.half
        let padded = count + Self.size
        let sum = UnsafeMutablePointer<Float>.allocate(capacity: padded)
        sum.initialize(repeating: 0, count: padded)
        defer { sum.deallocate() }

        var one: Float = 1
        // A volta do vDSP sai 64 vezes maior que o sinal (ver a conta em `forward`).
        var scale: Float = 1 / Self.norm
        let step = vDSP_Stride(frames)
        for frame in 0..<frames {
            vDSP_vsmul(real + frame, step, &one, even, 1, vDSP_Length(half))
            vDSP_vsmul(imag + frame, step, &one, odd, 1, vDSP_Length(half))
            odd[0] = real[half * frames + frame]
            vDSP_DFT_Execute(inverseSetup, even, odd, outReal, outImag)
            var split = DSPSplitComplex(realp: outReal, imagp: outImag)
            window.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half))
            }
            let target = sum + frame * Self.hop
            vDSP_vsma(window, 1, &scale, target, 1, target, 1, vDSP_Length(Self.size))
        }
        // Cada amostra foi somada por 4 quadros (menos nas pontas): divide pelo número de quadros que a cobrem.
        var quarter: Float = 0.25
        vDSP_vsmul(sum + half, 1, &quarter, signal, 1, vDSP_Length(count))
        func fix(_ index: Int) {
            let position = index + half
            let last = min(frames - 1, position / Self.hop)
            let first = position < Self.size - Self.hop ? 0 : (position - Self.size + Self.hop) / Self.hop
            signal[index] = sum[position] / Float(last - first + 1)
        }
        // Só perto das pontas a conta não dá 4.
        let edge = min(count, Self.size)
        for index in 0..<edge { fix(index) }
        for index in max(edge, count - Self.size)..<count { fix(index) }
    }
}
