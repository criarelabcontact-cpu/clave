import AppKit
import ClaveEngine
import ClaveStems
import SwiftUI

/// As cores da marca Clave. A fonte é `marca/cores.json`; um teste confere que este arquivo diz o mesmo.
enum Brand {
    /// Uma cor em vermelho, verde e azul, de 0 a 1.
    struct RGB: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double

        init(hex: UInt32) {
            red = Double((hex >> 16) & 0xFF) / 255
            green = Double((hex >> 8) & 0xFF) / 255
            blue = Double(hex & 0xFF) / 255
        }

        /// "#FFB02E" ou "ffb02e".
        init?(hexText: String) {
            let text = hexText.hasPrefix("#") ? String(hexText.dropFirst()) : hexText
            guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
            self.init(hex: value)
        }

        var hexText: String {
            String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
        }

        /// O quanto a cor é clara, na medida usada para conferir contraste (0 = preto, 1 = branco).
        var luminance: Double {
            func linear(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// O contraste com outra cor, de 1 (iguais) a 21 (preto e branco). Texto pede 4,5 ou mais.
        func contrast(with other: RGB) -> Double {
            let lighter = max(luminance, other.luminance), darker = min(luminance, other.luminance)
            return (lighter + 0.05) / (darker + 0.05)
        }

        var color: Color { Color(red: red, green: green, blue: blue) }
        var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    }

    // Modo escuro.
    static let noite = RGB(hex: 0x141016)
    static let carvao = RGB(hex: 0x1E1921)
    static let grafite = RGB(hex: 0x2B2430)
    static let linha = RGB(hex: 0x3D3443)
    static let cinzaLilas = RGB(hex: 0xB3A9B8)
    static let marfim = RGB(hex: 0xF3ECE0)
    // Modo claro.
    static let nevoa = RGB(hex: 0xF5F3F7)
    static let branco = RGB(hex: 0xFFFFFF)
    static let linhaClara = RGB(hex: 0xE2DCE6)
    static let cinza = RGB(hex: 0x6B6170)
    static let tinta = RGB(hex: 0x1B161D)
    static let ambarEscuro = RGB(hex: 0x9A5B00)
    // Destaque, madeira e decks.
    static let ambar = RGB(hex: 0xFFB02E)
    static let jacaranda = RGB(hex: 0x7B2D3F)
    static let anil = RGB(hex: 0x6EA8FF)

    /// A cor de cada parte da faixa.
    static func stem(_ kind: StemKind) -> RGB {
        switch kind {
        case .voice: return RGB(hex: 0xFF8FB1)
        case .melody: return RGB(hex: 0xB79CFF)
        case .bass: return RGB(hex: 0x3DD6A3)
        case .drums: return RGB(hex: 0xFF7A4D)
        }
    }

    /// A roda de tons: doze matizes com a mesma luz. Casas 1 a 12; os menores (letra A) mais vivos, os
    /// maiores (letra B) mais claros.
    private static let minorKeys: [UInt32] = [0xF4877F, 0xEB9251, 0xD2A333, 0xA8B446, 0x70C174, 0x1DC6A6, 0x00C2D3, 0x40B7F3, 0x81A8FF, 0xB198F7, 0xD58CDA, 0xEC85AF]
    private static let majorKeys: [UInt32] = [0xFFC0BA, 0xFEC7A2, 0xEDD198, 0xD2DB9E, 0xB4E3B4, 0x9BE6D1, 0x93E4ED, 0xA0DDFF, 0xBBD4FF, 0xD7CAFF, 0xF0C3F2, 0xFFBFD7]

    static func key(_ key: MusicalKey) -> RGB {
        RGB(hex: (key.isMinor ? minorKeys : majorKeys)[key.number - 1])
    }

    /// O papel de cada cor num modo da janela.
    struct Scheme {
        /// O fundo da janela.
        let background: RGB
        /// Painéis sobre o fundo: a área da onda, a barra lateral.
        let surface: RGB
        let line: RGB
        let text: RGB
        let secondaryText: RGB
        /// O âmbar como preenchimento (botão principal, agulha, deck A).
        let accent: RGB
        /// O âmbar como texto ou traço fino sobre o fundo.
        let accentText: RGB
        /// O que vai escrito em cima do âmbar, das cores dos decks e das casas da roda de tons.
        let onColor: RGB
        let deckA: RGB
        let deckB: RGB
    }

    static let dark = Scheme(
        background: noite, surface: carvao, line: linha, text: marfim, secondaryText: cinzaLilas,
        accent: ambar, accentText: ambar, onColor: tinta, deckA: ambar, deckB: anil)
    static let light = Scheme(
        background: nevoa, surface: branco, line: linhaClara, text: tinta, secondaryText: cinza,
        accent: ambar, accentText: ambarEscuro, onColor: tinta, deckA: ambar, deckB: anil)

    /// Uma cor que muda sozinha com o modo da janela (claro ou escuro).
    static func dynamic(_ role: KeyPath<Scheme, RGB>) -> Color {
        let darkColor = dark[keyPath: role].nsColor, lightColor = light[keyPath: role].nsColor
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkColor : lightColor
        })
    }
}

extension Color {
    static let brandBackground = Brand.dynamic(\.background)
    static let brandSurface = Brand.dynamic(\.surface)
    static let brandLine = Brand.dynamic(\.line)
    static let brandText = Brand.dynamic(\.text)
    static let brandSecondaryText = Brand.dynamic(\.secondaryText)
    static let brandAccent = Brand.dynamic(\.accent)
    static let brandAccentText = Brand.dynamic(\.accentText)
    static let brandOnColor = Brand.dynamic(\.onColor)
    static let brandDeckA = Brand.dynamic(\.deckA)
    static let brandDeckB = Brand.dynamic(\.deckB)

    /// A cor de um deck.
    static func brandDeck(_ deck: DeckID) -> Color { deck == .a ? brandDeckA : brandDeckB }
}
