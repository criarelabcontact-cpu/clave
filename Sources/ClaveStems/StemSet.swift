import Foundation

/// Voz, baixo e bateria de uma faixa, em 16 bits e dois canais, alinhados quadro a quadro com ela.
///
/// A melodia não é guardada: é a faixa menos as outras três. Assim, com as quatro partes no mesmo nível,
/// o que se ouve é a faixa original, sem nenhuma perda, e a memória fica um quarto menor.
public final class StemSet: @unchecked Sendable {
    /// As partes que ficam guardadas, na ordem dos planos.
    public static let stored: [StemKind] = [.voice, .bass, .drums]
    /// O valor de 16 bits que corresponde a 1,0.
    public static let scale: Float = 32_767

    public let frames: Int
    private let planes: [UnsafeMutablePointer<Int16>]

    /// Um conjunto em silêncio.
    public init(frames: Int) {
        self.frames = max(0, frames)
        planes = (0..<6).map { _ in
            let plane = UnsafeMutablePointer<Int16>.allocate(capacity: max(1, frames))
            plane.initialize(repeating: 0, count: max(1, frames))
            return plane
        }
    }

    deinit {
        for plane in planes { plane.deallocate() }
    }

    /// As amostras de uma parte guardada (voz, baixo ou bateria) num canal (0 = esquerdo, 1 = direito).
    public func plane(_ kind: StemKind, channel: Int) -> UnsafeMutablePointer<Int16> {
        guard let index = Self.stored.firstIndex(of: kind) else {
            preconditionFailure("a melodia é calculada, não guardada")
        }
        return planes[index * 2 + (channel == 0 ? 0 : 1)]
    }

    /// Quantos bytes os seis planos ocupam.
    public var byteCount: Int { frames * 6 * MemoryLayout<Int16>.size }
}
