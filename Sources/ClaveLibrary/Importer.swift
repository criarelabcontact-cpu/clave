import Foundation

public struct ImportSummary: Equatable, Sendable {
    /// Faixas novas, na ordem em que entraram.
    public var added: [Int64] = []
    /// Arquivos que já estavam na coleção.
    public var duplicates = 0
    /// Arquivos soltos que não são áudio.
    public var ignored = 0

    public init() {}
}

/// Leva arquivos e pastas para dentro da coleção.
public enum Importer {
    public static let audioExtensions: Set<String> = ["mp3", "wav", "aif", "aiff", "m4a", "flac", "ogg"]

    static func isAudio(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased()) && !url.lastPathComponent.hasPrefix(".")
    }

    /// Os arquivos de áudio dentro do que foi dado. Entra nas subpastas, pula ocultos e pacotes, não repete nada.
    public static func audioFiles(in urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        func add(_ url: URL) {
            let standardized = url.standardizedFileURL
            guard isAudio(standardized), seen.insert(standardized.path).inserted else { return }
            result.append(standardized)
        }

        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else {
                add(url)
                continue
            }
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var found: [URL] = []
            while let file = enumerator?.nextObject() as? URL {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { found.append(file) }
            }
            found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }.forEach(add)
        }
        return result
    }

    /// Adiciona à coleção o que ainda não está nela. As faixas novas entram na fila de análise (estado "queued").
    public static func importFiles(_ urls: [URL], into store: TrackStore) async throws -> ImportSummary {
        var summary = ImportSummary()
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
               !isDirectory.boolValue, !isAudio(url) {
                summary.ignored += 1
            }
        }
        for file in audioFiles(in: urls) {
            if try store.contains(path: file.path) {
                summary.duplicates += 1
                continue
            }
            let (metadata, duration) = await MetadataReader.read(url: file)
            if let track = try store.add(path: file.path, metadata: metadata, duration: duration) {
                summary.added.append(track.id)
            } else {
                summary.duplicates += 1
            }
        }
        return summary
    }
}
