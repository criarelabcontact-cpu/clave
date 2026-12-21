import Accelerate
import Foundation

/// Transformada de Fourier em janelas (STFT), compartilhada por tempo, tom e energia.
enum Spectrum {
    /// Número de quadros que `forEachFrame` produz.
    static func frameCount(sampleCount: Int, hop: Int) -> Int {
        sampleCount / hop + 1
    }

    /// Chama `body` para cada quadro, com as magnitudes das `fftSize / 2` primeiras faixas de frequência.
    ///
    /// O quadro `i` é centrado na amostra `i * hop`; as bordas são completadas com silêncio.
    /// A faixa 0 mistura a componente contínua com a de Nyquist e deve ser ignorada.
    static func forEachFrame(
        samples: [Float],
        fftSize: Int,
        hop: Int,
        body: (_ frame: Int, _ magnitudes: UnsafeBufferPointer<Float>) -> Void
    ) {
        precondition(fftSize > 1 && fftSize & (fftSize - 1) == 0, "fftSize precisa ser potência de 2")
        precondition(hop > 0)
        let log2n = vDSP_Length(fftSize.trailingZeroBitCount)
        guard !samples.isEmpty, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return }
        defer { vDSP_destroy_fftsetup(setup) }

        let half = fftSize / 2
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_DENORM))
        var frame = [Float](repeating: 0, count: fftSize)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var magnitudes = [Float](repeating: 0, count: half)
        let frames = frameCount(sampleCount: samples.count, hop: hop)

        samples.withUnsafeBufferPointer { source in
            window.withUnsafeBufferPointer { windowPointer in
                frame.withUnsafeMutableBufferPointer { framePointer in
                    real.withUnsafeMutableBufferPointer { realPointer in
                        imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                            magnitudes.withUnsafeMutableBufferPointer { magnitudePointer in
                                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                                for index in 0..<frames {
                                    let start = index * hop - half
                                    let from = max(0, start)
                                    let to = min(source.count, start + fftSize)
                                    vDSP_vclr(framePointer.baseAddress!, 1, vDSP_Length(fftSize))
                                    if to > from {
                                        vDSP_vmul(
                                            source.baseAddress! + from, 1,
                                            windowPointer.baseAddress! + (from - start), 1,
                                            framePointer.baseAddress! + (from - start), 1,
                                            vDSP_Length(to - from))
                                    }
                                    framePointer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                                    }
                                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                                    vDSP_zvabs(&split, 1, magnitudePointer.baseAddress!, 1, vDSP_Length(half))
                                    body(index, UnsafeBufferPointer(magnitudePointer))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
