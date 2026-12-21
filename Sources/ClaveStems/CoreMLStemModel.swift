import CoreML
import CryptoKit
import Foundation

/// O modelo SCNet, em Core ML. Ver `modelos/LEIA-ME.md`.
public final class CoreMLStemModel: StemModel {
    public static let packageName = "SCNet_fp32.mlpackage"

    public enum Failure: Error, Equatable {
        /// O pacote do modelo não está onde deveria.
        case missing
        /// O pacote existe, mas não carrega ou não é o modelo esperado.
        case unreadable(String)
    }

    /// Os arquivos do pacote e a assinatura (SHA-256) de cada um, como foram conferidos em 18/12/2026.
    /// Um pacote diferente disto não chega ao Core ML: o leitor dele derruba o programa com um arquivo estragado.
    static let expectedFiles: [(path: String, sha256: String)] = [
        ("Manifest.json", "ec12c22b1fde29a7427e665c223d9f69fa5987f7759d6b61cf1d4a19a41d5dea"),
        ("Data/com.apple.CoreML/model.mlmodel", "1a96b1efe357797abca675f0d854924a6056b7cc8785ebe4725febd9aae124d0"),
        ("Data/com.apple.CoreML/weights/weight.bin", "19068667fcbdb502673e9b15a3887170303b4c5aac99550dc923ad11f794cd37"),
    ]

    private static let plane = StemTransform.bins * StemSeparator.frames
    private static let inputShape: [NSNumber] = [1, 4, NSNumber(value: StemTransform.bins), NSNumber(value: StemSeparator.frames)]
    private static let outputShape: [NSNumber] = [1, 16, NSNumber(value: StemTransform.bins), NSNumber(value: StemSeparator.frames)]

    private let model: MLModel
    private let input: MLMultiArray
    /// Uma faixa por vez: a entrada do modelo é um vetor só.
    private let lock = NSLock()

    private init(model: MLModel, input: MLMultiArray) {
        self.model = model
        self.input = input
    }

    /// Onde o app e o comando de terminal guardam o modelo já preparado para este Mac.
    public static var sharedPreparedFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("local.clave.app").appendingPathComponent("modelo-stems")
    }

    /// Carrega o modelo (processador e placa de vídeo). Leva cerca de 1 s.
    ///
    /// O pacote precisa ser "preparado" para o Mac antes de carregar. Isso é feito uma vez só, em `folder`, e
    /// reaproveitado nas cargas seguintes e entre aberturas do app: o sistema guarda cerca de 49 MB de apoio
    /// para cada caminho de onde um modelo é carregado, então um caminho novo a cada carga ia enchendo o disco.
    public static func load(package: URL, preparedIn folder: URL) async throws -> CoreMLStemModel {
        let manager = FileManager.default
        guard manager.fileExists(atPath: package.appendingPathComponent("Manifest.json").path) else { throw Failure.missing }
        for file in expectedFiles {
            guard sha256(of: package.appendingPathComponent(file.path)) == file.sha256 else {
                throw Failure.unreadable("o arquivo do modelo está diferente do original (\(file.path))")
            }
        }
        do {
            let compiled = try await prepared(package, in: folder)
            let configuration = MLModelConfiguration()
            // Processador e placa de vídeo dão o mesmo resultado do processador sozinho, em menos da metade do tempo.
            configuration.computeUnits = .cpuAndGPU
            let model = try MLModel(contentsOf: compiled, configuration: configuration)
            let description = model.modelDescription
            guard description.inputDescriptionsByName["spec"]?.multiArrayConstraint?.shape == inputShape,
                  description.outputDescriptionsByName["stems"]?.multiArrayConstraint?.shape == outputShape
            else { throw Failure.unreadable("o pacote não é o modelo de stems esperado") }
            let input = try MLMultiArray(shape: inputShape, dataType: .float32)
            return CoreMLStemModel(model: model, input: input)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreadable(String(describing: error))
        }
    }

    /// O modelo preparado, pronto para carregar: o que já está em `folder`, se estiver inteiro, ou um novo.
    private static func prepared(_ package: URL, in folder: URL) async throws -> URL {
        let manager = FileManager.default
        let tag = String(expectedFiles[expectedFiles.count - 1].sha256.prefix(12))
        let compiled = folder.appendingPathComponent("SCNet-\(tag).mlmodelc")
        let record = folder.appendingPathComponent("SCNet-\(tag).conferido")
        if isWhole(compiled, record) { return compiled }
        // Não há, ou falta um pedaço (o sistema limpa a pasta de caches quando o disco aperta): refaz. Um
        // modelo preparado pela metade não pode chegar ao Core ML, que derruba o programa com arquivo estragado.
        try? manager.removeItem(at: record)
        try? manager.removeItem(at: compiled)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = try await MLModel.compileModel(at: package)
        do {
            try manager.moveItem(at: temporary, to: compiled)
        } catch {
            // Outro Clave (ou o comando de terminal) pôs o dele no lugar no mesmo instante: serve o dele.
            try? manager.removeItem(at: temporary)
            guard manager.fileExists(atPath: compiled.path) else { throw error }
        }
        // A ficha de conferência: a assinatura de cada arquivo do modelo preparado.
        let lines = files(in: compiled).compactMap { path in
            sha256(of: compiled.appendingPathComponent(path)).map { "\($0) \(path)" }
        }
        try lines.joined(separator: "\n").write(to: record, atomically: true, encoding: .utf8)
        return compiled
    }

    /// `true` se o modelo preparado tem exatamente os arquivos da ficha, com as mesmas assinaturas.
    private static func isWhole(_ compiled: URL, _ record: URL) -> Bool {
        guard let text = try? String(contentsOf: record, encoding: .utf8) else { return false }
        var listed: Set<String> = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, sha256(of: compiled.appendingPathComponent(String(parts[1]))) == String(parts[0]) else {
                return false
            }
            listed.insert(String(parts[1]))
        }
        return !listed.isEmpty && Set(files(in: compiled)) == listed
    }

    /// Os arquivos dentro de uma pasta, com o caminho a partir dela, em ordem.
    private static func files(in folder: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let base = folder.standardizedFileURL.path
        var result: [String] = []
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            result.append(String(url.standardizedFileURL.path.dropFirst(base.count + 1)))
        }
        return result.sorted()
    }

    /// A assinatura SHA-256 de um arquivo, em hexadecimal; `nil` se ele não abre.
    static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func predict(spec: UnsafePointer<Float>, stems: UnsafeMutablePointer<Float>) throws {
        lock.lock()
        defer { lock.unlock() }
        let plane = Self.plane
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            buffer.baseAddress?.update(from: spec, count: min(buffer.count, 4 * plane))
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["spec": input])
        guard let output = try model.prediction(from: provider).featureValue(for: "stems")?.multiArrayValue,
              output.dataType == .float32, output.count == 16 * plane
        else { throw Failure.unreadable("o modelo devolveu um resultado fora do formato") }
        // O resultado costuma vir contíguo; se não vier, lê elemento a elemento pelos passos que ele informa.
        let steps = output.strides.map(\.intValue)
        output.withUnsafeBufferPointer(ofType: Float.self) { buffer in
            guard let base = buffer.baseAddress else { return }
            if steps == [16 * plane, plane, StemSeparator.frames, 1], buffer.count >= 16 * plane {
                stems.update(from: base, count: 16 * plane)
            } else if steps.count == 4 {
                for source in 0..<16 {
                    for bin in 0..<StemTransform.bins {
                        let from = base + source * steps[1] + bin * steps[2]
                        let to = stems + source * plane + bin * StemSeparator.frames
                        for frame in 0..<StemSeparator.frames { to[frame] = from[frame * steps[3]] }
                    }
                }
            }
        }
    }
}
