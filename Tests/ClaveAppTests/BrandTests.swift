import ClaveEngine
import ClaveStems
import Foundation
import Testing
@testable import ClaveApp

struct BrandTests {
    /// O arquivo de cores da marca, em `marca/cores.json`.
    static func brandFile() throws -> [String: [String: String]] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("marca").appendingPathComponent("cores.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: [String: String]])
    }

    @Test func hexTextGoesBothWays() {
        let amber = Brand.RGB(hex: 0xFFB02E)
        #expect(amber.hexText == "#FFB02E")
        #expect(Brand.RGB(hexText: "#FFB02E") == amber)
        #expect(Brand.RGB(hexText: "ffb02e") == amber)
        #expect(Brand.RGB(hexText: "#FFB0") == nil)
        #expect(Brand.RGB(hexText: "#GGGGGG") == nil)
        #expect(abs(amber.red - 1) < 1e-9 && abs(amber.green - 176.0 / 255) < 1e-9)
    }

    @Test func contrastFollowsTheUsualFormula() {
        let white = Brand.RGB(hex: 0xFFFFFF), black = Brand.RGB(hex: 0x000000)
        #expect(abs(white.contrast(with: black) - 21) < 1e-6)
        #expect(abs(black.contrast(with: white) - 21) < 1e-6)
        #expect(white.contrast(with: white) == 1)
        // O par principal da marca, como está no guia: 16 para 1.
        #expect(abs(Brand.marfim.contrast(with: Brand.noite) - 16.0) < 0.1)
    }

    @Test func theAppUsesTheColorsOfTheBrandFile() throws {
        let file = try Self.brandFile()
        let dark = try #require(file["modo_escuro"]), light = try #require(file["modo_claro"])
        #expect(Brand.noite.hexText == dark["Noite"])
        #expect(Brand.carvao.hexText == dark["Carvão"])
        #expect(Brand.grafite.hexText == dark["Grafite"])
        #expect(Brand.linha.hexText == dark["Linha"])
        #expect(Brand.cinzaLilas.hexText == dark["Cinza-lilás"])
        #expect(Brand.marfim.hexText == dark["Marfim"])
        #expect(Brand.nevoa.hexText == light["Névoa"])
        #expect(Brand.branco.hexText == light["Branco"])
        #expect(Brand.linhaClara.hexText == light["Linha clara"])
        #expect(Brand.cinza.hexText == light["Cinza"])
        #expect(Brand.tinta.hexText == light["Tinta"])
        #expect(Brand.ambarEscuro.hexText == light["Âmbar escuro"])
        #expect(Brand.ambar.hexText == file["identidade"]?["Âmbar"])
        #expect(Brand.jacaranda.hexText == file["identidade"]?["Jacarandá"])
        #expect(Brand.ambar.hexText == file["decks"]?["Deck A"])
        #expect(Brand.anil.hexText == file["decks"]?["Deck B"])
        #expect(Brand.stem(.voice).hexText == file["stems"]?["Voz"])
        #expect(Brand.stem(.melody).hexText == file["stems"]?["Melodia"])
        #expect(Brand.stem(.bass).hexText == file["stems"]?["Baixo"])
        #expect(Brand.stem(.drums).hexText == file["stems"]?["Bateria"])
    }

    @Test func theKeyWheelIsTheOneOfTheBrandFile() throws {
        let wheel = try #require(try Self.brandFile()["roda_de_tons"])
        #expect(wheel.count == 24)
        for key in (0..<24).compactMap(MusicalKey.init(index:)) {
            #expect(Brand.key(key).hexText == wheel[key.code], "tom \(key.code)")
        }
    }

    @Test func textIsReadableInBothModes() {
        for scheme in [Brand.dark, Brand.light] {
            // Texto sobre o fundo e sobre os painéis.
            #expect(scheme.text.contrast(with: scheme.background) >= 7)
            #expect(scheme.text.contrast(with: scheme.surface) >= 7)
            #expect(scheme.secondaryText.contrast(with: scheme.background) >= 4.5)
            #expect(scheme.secondaryText.contrast(with: scheme.surface) >= 4.5)
            // O âmbar usado como texto ou traço (no claro é o âmbar escuro).
            #expect(scheme.accentText.contrast(with: scheme.background) >= 4.5)
            #expect(scheme.accentText.contrast(with: scheme.surface) >= 4.5)
            // O que vai escrito em cima do âmbar e das cores dos decks.
            #expect(scheme.onColor.contrast(with: scheme.accent) >= 4.5)
            #expect(scheme.onColor.contrast(with: scheme.deckA) >= 4.5)
            #expect(scheme.onColor.contrast(with: scheme.deckB) >= 4.5)
            // A linha de separação se distingue do fundo.
            #expect(scheme.line.contrast(with: scheme.background) >= 1.15)
        }
        #expect(Brand.dark.background == Brand.noite && Brand.light.background == Brand.nevoa)
        #expect(Brand.dark.accentText == Brand.ambar && Brand.light.accentText == Brand.ambarEscuro)
    }

    @Test func everyKeyChipIsReadable() {
        // O código do tom é escrito em tinta escura sobre a cor da casa, nos dois modos.
        for key in (0..<24).compactMap(MusicalKey.init(index:)) {
            #expect(Brand.tinta.contrast(with: Brand.key(key)) >= 4.5, "tom \(key.code)")
        }
    }
}
