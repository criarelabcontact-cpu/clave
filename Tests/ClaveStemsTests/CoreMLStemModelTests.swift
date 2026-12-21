import ClaveStems
import Foundation
import Testing

struct CoreMLStemModelTests {
    /// O pacote do modelo, se estiver na pasta `modelos/` do projeto (ele não entra no git).
    static var package: URL? {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("modelos").appendingPathComponent(CoreMLStemModel.packageName)
        return FileManager.default.fileExists(atPath: url.appendingPathComponent("Manifest.json").path) ? url : nil
    }

    /// Onde os testes guardam o modelo preparado: sempre no mesmo lugar (dentro de `.build`, fora do git),
    /// porque o sistema guarda 49 MB de apoio para cada caminho diferente de onde um modelo é carregado.
    static func prepared(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build").appendingPathComponent("clave-testes-modelo").appendingPathComponent(name)
    }

    static func files(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func missingPackageSaysSo() async {
        let folder = StemWavTests.Folder()
        await #expect(throws: CoreMLStemModel.Failure.missing) {
            _ = try await CoreMLStemModel.load(
                package: folder.url.appendingPathComponent(CoreMLStemModel.packageName), preparedIn: folder.url)
        }
    }

    @Test func theModelIsPreparedOnceAndReused() async throws {
        guard let package = Self.package else { return }
        let folder = Self.prepared("reuso")
        try? FileManager.default.removeItem(at: folder)
        _ = try await CoreMLStemModel.load(package: package, preparedIn: folder)
        let names = Self.files(in: folder)
        // Um modelo preparado e a ficha de conferência dele; nada com nome sorteado.
        #expect(names.count == 2)
        let compiled = folder.appendingPathComponent(try #require(names.first { $0.hasSuffix(".mlmodelc") }))
        let born = try FileManager.default.attributesOfItem(atPath: compiled.path)[.creationDate] as? Date
        // Carregar de novo (outra faixa, outra abertura do app) usa o mesmo, sem preparar outro.
        _ = try await CoreMLStemModel.load(package: package, preparedIn: folder)
        #expect(Self.files(in: folder) == names)
        #expect(try FileManager.default.attributesOfItem(atPath: compiled.path)[.creationDate] as? Date == born)
    }

    @Test func aDamagedPreparedModelIsRebuilt() async throws {
        guard let package = Self.package else { return }
        let folder = Self.prepared("estragado")
        try? FileManager.default.removeItem(at: folder)
        _ = try await CoreMLStemModel.load(package: package, preparedIn: folder)
        let compiled = folder.appendingPathComponent(try #require(Self.files(in: folder).first { $0.hasSuffix(".mlmodelc") }))
        // O sistema pode apagar pedaços da pasta de caches quando o disco aperta: um arquivo some.
        let inside = try #require(FileManager.default.enumerator(at: compiled, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent == "weight.bin" })
        let whole = (try FileManager.default.attributesOfItem(atPath: inside.path)[.size] as? NSNumber)?.intValue
        try Data("pela metade".utf8).write(to: inside)
        // O modelo estragado não chega ao sistema (que derrubaria o app): é refeito.
        _ = try await CoreMLStemModel.load(package: package, preparedIn: folder)
        let again = (try FileManager.default.attributesOfItem(atPath: inside.path)[.size] as? NSNumber)?.intValue
        #expect(again == whole)
        #expect(Self.files(in: folder).count == 2)
    }

    @Test func aFolderThatIsNotAModelSaysSo() async throws {
        let folder = StemWavTests.Folder()
        let fake = folder.url.appendingPathComponent(CoreMLStemModel.packageName)
        try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: fake.appendingPathComponent("Manifest.json"))
        do {
            _ = try await CoreMLStemModel.load(package: fake, preparedIn: folder.url)
            Issue.record("devia ter falhado")
        } catch let failure as CoreMLStemModel.Failure {
            guard case .unreadable = failure else { Issue.record("falha errada: \(failure)"); return }
        }
    }

    /// Só roda com o modelo na pasta `modelos/` (ele não entra no git). Sem ele, passa sem conferir nada.
    @Test func separatesABassNoteFromSharpClicks() async throws {
        guard let package = Self.package else {
            print("modelo de stems ausente em modelos/: teste com o modelo de verdade não rodou")
            return
        }
        let model = try await CoreMLStemModel.load(package: package, preparedIn: Self.prepared("reuso"))
        // 12 s: uma nota grave contínua (55 Hz) e estalos de ruído a cada quarto de segundo.
        let count = 12 * 44_100
        let noise = stemNoise(count, seed: 21, amplitude: 0.3)
        let mix: [Float] = (0..<count).map { index in
            let time = Double(index) / 44_100
            let click = time.truncatingRemainder(dividingBy: 0.25) < 0.03 ? noise[index] : 0
            return Float(0.4 * sin(2 * Double.pi * 55 * time)) + click
        }
        let stems = try StemSeparator.separate(left: mix, right: mix, frames: count, model: model)

        var energy: [StemKind: Double] = [:]
        var whole = 0.0, worstSum = 0
        let buffers = StemKind.allCases.map { kind -> [Int16] in
            var buffer = [Int16](repeating: 0, count: 2 * count)
            StemWav.fill(kind, stems: stems, left: mix, right: mix, start: 0, count: count, into: &buffer)
            return buffer
        }
        for index in 0..<count {
            let original = Int((max(-1, min(1, mix[index])) * 32_767).rounded())
            var sum = 0
            for (kind, buffer) in zip(StemKind.allCases, buffers) {
                let value = Int(buffer[index * 2])
                sum += value
                energy[kind, default: 0] += Double(value * value)
            }
            whole += Double(original * original)
            worstSum = max(worstSum, abs(sum - original))
        }
        // A nota grave vai para o baixo, e não sobra quase nada na voz.
        #expect(energy[.bass, default: 0] / whole > 0.8)
        #expect(energy[.voice, default: 0] / whole < 0.02)
        // As quatro partes somadas devolvem a faixa.
        #expect(worstSum <= 1)
        // O modelo prepara os arquivos dele na pasta de trabalho e os apaga ao sair.
        _ = model
    }
}
