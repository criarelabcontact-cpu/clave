import ClaveLanguage
import Foundation

/// As quatro partes em que uma faixa é separada, na ordem em que aparecem na tela.
public enum StemKind: Int, CaseIterable, Sendable {
    case voice, melody, bass, drums

    public var label: String {
        switch self {
        case .voice: return L("Voz")
        case .melody: return L("Melodia")
        case .bass: return L("Baixo")
        case .drums: return L("Bateria")
        }
    }

    /// Como a parte aparece no nome de um arquivo exportado.
    public var fileTag: String { label.lowercased() }
}

/// O modelo de separação: um trecho de 11 s em espectro entra, as quatro fontes saem.
public protocol StemModel: AnyObject {
    /// `spec`: 4 planos (canal × parte real, parte imaginária) de 2 049 bins × 476 quadros, o tempo por dentro.
    /// `stems`: 16 planos (fonte × canal × real/imaginária), fontes na ordem bateria, baixo, outros, voz.
    func predict(spec: UnsafePointer<Float>, stems: UnsafeMutablePointer<Float>) throws
}
