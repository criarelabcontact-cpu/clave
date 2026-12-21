import ClaveLanguage
import ClaveEngine
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Desenha a capa com o código do tom por cima, para ler o tom na telinha do player.
public enum CoverRenderer {
    /// Lado da capa gerada, em pixels. Players de cabine mostram a capa pequena; 600 basta e pesa pouco.
    public static let size = 600

    /// A cor do tom: a mesma da tabela do app (a casa 1 começa no vermelho e as cores dão a volta no círculo).
    public static func rgb(for key: MusicalKey) -> (r: Double, g: Double, b: Double) {
        let hue = Double(key.number - 1) / 12
        let saturation = key.isMinor ? 0.55 : 0.30
        let brightness = key.isMinor ? 0.95 : 1.0
        let sector = hue * 6
        let index = Int(sector) % 6
        let fraction = sector - Double(Int(sector))
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * fraction)
        let t = brightness * (1 - saturation * (1 - fraction))
        switch index {
        case 0: return (brightness, t, p)
        case 1: return (q, brightness, p)
        case 2: return (p, brightness, t)
        case 3: return (p, q, brightness)
        case 4: return (t, p, brightness)
        default: return (brightness, p, q)
        }
    }

    /// Devolve um JPEG quadrado. `original` vazia ou ilegível = fundo liso na cor do tom.
    /// Com `style == .original` não há o que desenhar e a resposta é `nil`.
    public static func render(original: Data?, key: MusicalKey, keyText: String, energy: Int?, style: CoverStyle) -> Data? {
        guard style != .original else { return nil }
        let side = CGFloat(size)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let tone = rgb(for: key)
        let toneColor = CGColor(srgbRed: tone.r, green: tone.g, blue: tone.b, alpha: 1)
        let ink = CGColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1)
        let paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let full = CGRect(x: 0, y: 0, width: side, height: side)

        // Fundo: a capa original cortada em quadrado, ou a cor do tom.
        context.setFillColor(toneColor)
        context.fill(full)
        let cover = original.flatMap(image)
        if let cover {
            let scale = max(side / CGFloat(cover.width), side / CGFloat(cover.height))
            let width = CGFloat(cover.width) * scale, height = CGFloat(cover.height) * scale
            context.interpolationQuality = .high
            context.draw(cover, in: CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height))
        }

        switch style {
        case .original:
            return nil
        case .decorative:
            // A capa inteira, com um selo no canto de baixo.
            let badge = CGRect(x: 24, y: 24, width: 216, height: 116)
            let path = CGPath(roundedRect: badge, cornerWidth: 22, cornerHeight: 22, transform: nil)
            context.addPath(path)
            context.setFillColor(toneColor)
            context.fillPath()
            context.addPath(path)
            context.setStrokeColor(paper)
            context.setLineWidth(5)
            context.strokePath()
            draw(keyText, in: badge.insetBy(dx: 16, dy: 14), color: ink, maxFontSize: 84, context: context)
        case .light:
            veil(context, full, white: 1, alpha: cover == nil ? 0.55 : 0.78)
            draw(keyText, in: full.insetBy(dx: 40, dy: 120), color: ink, maxFontSize: 300, context: context)
        case .dark:
            veil(context, full, white: 0, alpha: cover == nil ? 0.80 : 0.72)
            draw(keyText, in: full.insetBy(dx: 40, dy: 120), color: paper, maxFontSize: 300, context: context)
        case .keyEnergy:
            veil(context, full, white: 0, alpha: cover == nil ? 0.80 : 0.72)
            draw(keyText, in: CGRect(x: 40, y: 250, width: side - 80, height: 300), color: paper, maxFontSize: 260, context: context)
            if let energy {
                draw(L("ENERGIA \(energy)"), in: CGRect(x: 40, y: 80, width: side - 80, height: 120), color: toneColor, maxFontSize: 88, context: context)
            }
        }

        guard let result = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private static func image(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size * 2,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Um véu claro ou escuro sobre a capa, para o tom aparecer bem por cima.
    private static func veil(_ context: CGContext, _ rect: CGRect, white: CGFloat, alpha: CGFloat) {
        context.setFillColor(CGColor(srgbRed: white, green: white, blue: white, alpha: alpha))
        context.fill(rect)
    }

    /// Escreve o texto centrado no retângulo, com a maior letra que couber.
    private static func draw(_ text: String, in rect: CGRect, color: CGColor, maxFontSize: CGFloat, context: CGContext) {
        var fontSize = maxFontSize
        var line: CTLine
        var bounds: CGRect
        repeat {
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
                ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]
            line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            fontSize -= 4
        } while (bounds.width > rect.width || bounds.height > rect.height) && fontSize > 12
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: rect.midX - bounds.width / 2 - bounds.minX,
            y: rect.midY - bounds.height / 2 - bounds.minY)
        CTLineDraw(line, context)
    }
}
