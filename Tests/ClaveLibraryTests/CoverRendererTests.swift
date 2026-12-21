import ClaveEngine
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClaveLibrary

private let key = MusicalKey(code: "6A")!

/// Uma "capa" cinza média, 300 × 200, em JPEG.
private func grayCover() -> Data {
    let context = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return output as Data
}

private struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(_ data: Data) throws {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        width = image.width
        height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = buffer
    }

    /// Brilho médio (0 a 255) de um retângulo; `top` conta a partir de cima.
    func brightness(left: Int = 0, top: Int = 0, width w: Int? = nil, height h: Int? = nil) -> Double {
        let w = w ?? width, h = h ?? height
        var sum = 0.0
        for y in top..<(top + h) {
            for x in left..<(left + w) {
                let i = (y * width + x) * 4
                sum += 0.299 * Double(bytes[i]) + 0.587 * Double(bytes[i + 1]) + 0.114 * Double(bytes[i + 2])
            }
        }
        return sum / Double(w * h)
    }
}

private func render(_ style: CoverStyle, original: Data? = grayCover(), text: String = "6A", energy: Int? = 7) -> Data? {
    CoverRenderer.render(original: original, key: key, keyText: text, energy: energy, style: style)
}

private let drawn: [CoverStyle] = [.decorative, .light, .dark, .keyEnergy]

@Test func rendersA600JpegForEachStyle() throws {
    for style in drawn {
        let data = try #require(render(style))
        #expect(data.starts(with: [0xFF, 0xD8]))
        #expect(data.count < 300_000)
        let pixels = try Pixels(data)
        #expect(pixels.width == CoverRenderer.size)
        #expect(pixels.height == CoverRenderer.size)
    }
}

@Test func stylesProduceDifferentImages() throws {
    let images = try drawn.map { try #require(render($0)) }
    #expect(Set(images).count == drawn.count)
    #expect(render(.dark, text: "6A") != render(.dark, text: "11B"))
    #expect(render(.keyEnergy, energy: 7) != render(.keyEnergy, energy: 8))
}

@Test func lightIsBrighterThanDark() throws {
    let light = try Pixels(try #require(render(.light))).brightness()
    let dark = try Pixels(try #require(render(.dark))).brightness()
    #expect(light > 170)
    #expect(dark < 80)
}

@Test func decorativeKeepsTheCoverAndAddsABadge() throws {
    let pixels = try Pixels(try #require(render(.decorative)))
    // Canto de cima à direita: a capa cinza continua lá.
    #expect(abs(pixels.brightness(left: 400, top: 20, width: 150, height: 150) - 127.5) < 6)
    // Canto de baixo à esquerda: o selo com o tom mudou a imagem.
    #expect(abs(pixels.brightness(left: 30, top: 470, width: 180, height: 100) - 127.5) > 20)
}

@Test func worksWithoutOriginalCover() throws {
    for style in drawn {
        let data = try #require(render(style, original: nil))
        #expect(try Pixels(data).width == CoverRenderer.size)
    }
    // Arquivo de capa estragado: desenha sobre fundo liso em vez de falhar.
    #expect(render(.dark, original: Data([1, 2, 3])) != nil)
    #expect(render(.decorative, original: nil) != render(.decorative))
}

@Test func originalStyleRendersNothing() {
    #expect(render(.original) == nil)
}

@Test func keyColoursMatchTheTable() {
    let minor = CoverRenderer.rgb(for: MusicalKey(code: "1A")!)
    #expect(abs(minor.r - 0.95) < 0.001)
    #expect(abs(minor.g - 0.4275) < 0.001)
    #expect(abs(minor.b - 0.4275) < 0.001)
    let major = CoverRenderer.rgb(for: MusicalKey(code: "5B")!)
    #expect(abs(major.g - 1.0) < 0.001)
    #expect(abs(major.r - 0.7) < 0.001)
}
