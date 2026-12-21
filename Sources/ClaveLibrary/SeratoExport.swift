import ClaveTags
import Foundation

/// O que aconteceu ao levar os cues para o Serato.
public struct SeratoSummary: Equatable, Sendable {
    public var written: Int
    /// O arquivo já tinha exatamente esses cues; não foi tocado.
    public var unchanged: Int
    /// Já tinha cues do Serato (ou as marcações antigas dele) e por isso ficou de fora.
    public var keptExistingCues: Int
    /// Formato em que o Clave não grava marcações do Serato (só MP3 e AIFF).
    public var unsupportedFormat: Int
    public var withoutCues: Int
    public var failures: [WriteOutcome]

    public init(written: Int = 0, unchanged: Int = 0, keptExistingCues: Int = 0, unsupportedFormat: Int = 0,
                withoutCues: Int = 0, failures: [WriteOutcome] = []) {
        self.written = written
        self.unchanged = unchanged
        self.keptExistingCues = keptExistingCues
        self.unsupportedFormat = unsupportedFormat
        self.withoutCues = withoutCues
        self.failures = failures
    }
}

/// Leva cues e playlists para o Serato. Feito pelas descrições públicas dos formatos; não foi conferido
/// no Serato de verdade, e por isso vem desligado nos Ajustes.
public enum SeratoExport {
    static let formats: Set<String> = ["mp3", "aif", "aiff"]
    static let maxCues = 8

    /// Grava os cues dentro dos arquivos, pela via segura (cópia, conferência do áudio, troca).
    public static func writeCues(
        _ tracks: [ExportTrack], replaceExisting: Bool, isCancelled: () -> Bool = { false },
        progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) -> SeratoSummary {
        var summary = SeratoSummary()
        for (position, item) in tracks.enumerated() {
            // Para entre uma faixa e outra, nunca no meio de uma gravação.
            if isCancelled() { break }
            defer { progress(position + 1, tracks.count) }
            guard !item.cues.isEmpty else {
                summary.withoutCues += 1
                continue
            }
            guard formats.contains(item.track.format) else {
                summary.unsupportedFormat += 1
                continue
            }
            do {
                let url = item.track.url
                guard FileManager.default.fileExists(atPath: url.path) else { throw SafeWriteError.fileMissing }
                let current = try TagFile.read(url: url)
                var markers = try current.seratoMarkers2.map { try SeratoMarkers2(frameData: $0) } ?? SeratoMarkers2()
                let cues = item.cues.sorted { $0.time < $1.time }.prefix(maxCues).enumerated().map { index, cue in
                    SeratoMarkers2.Cue(index: index, milliseconds: Int((cue.time * 1000).rounded()), name: "")
                }
                if markers.cues == cues, !current.hasOldSeratoMarkers {
                    summary.unchanged += 1
                    continue
                }
                // O Serato prefere as marcações antigas quando elas existem, e o Clave não sabe regravá-las:
                // arquivo que as tem fica sempre de fora.
                if current.hasOldSeratoMarkers || (!markers.cues.isEmpty && !replaceExisting) {
                    summary.keptExistingCues += 1
                    continue
                }
                markers.replaceCues(cues)
                var changes = TagChanges()
                changes.seratoMarkers2 = .set(markers.frameData())
                try SafeTagWriter.apply(changes, to: url)
                summary.written += 1
            } catch {
                summary.failures.append(WriteOutcome(id: item.track.id, title: item.track.title, result: .failed(tagUserMessage(for: error))))
            }
        }
        return summary
    }

    // MARK: - Crates

    private static func utf16(_ text: String) -> [UInt8] {
        text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }

    private static func record(_ tag: String, _ data: [UInt8]) -> [UInt8] {
        let size = data.count
        return Array(tag.utf8) + [UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF), UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)] + data
    }

    /// O conteúdo de um arquivo `.crate`: a versão e uma faixa por registro, com o caminho relativo à raiz do disco.
    public static func crateData(paths: [String]) -> Data {
        var out = record("vrsn", utf16("1.0/Serato ScratchLive Crate"))
        for path in paths { out += record("otrk", record("ptrk", utf16(path))) }
        return Data(out)
    }

    /// A raiz do disco em que o caminho está: "/" para o disco do Mac, "/Volumes/Nome" para os outros.
    static func volumeRoot(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count >= 2, parts[0] == "Volumes" { return "/Volumes/\(parts[1])" }
        return "/"
    }

    /// Cria um crate por playlist em `_Serato_/Subcrates`, com o nome "Clave%%…". O Serato só enxerga num
    /// crate as faixas do mesmo disco da pasta `_Serato_`; as de outros discos ficam de fora e são contadas.
    public static func writeCrates(
        _ playlists: [ExportPlaylist], tracks: [ExportTrack], seratoFolder: URL
    ) throws -> (crates: Int, skippedOtherVolume: Int) {
        let folder = seratoFolder.appendingPathComponent("Subcrates")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let root = volumeRoot(seratoFolder.path)
        let pathByID = Dictionary(tracks.map { ($0.track.id, $0.track.path) }, uniquingKeysWith: { first, _ in first })
        var crates = 0
        var skipped = 0
        func safe(_ name: String) -> String {
            name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "%%", with: "-")
        }
        func walk(_ list: [ExportPlaylist], prefix: [String]) throws {
            for playlist in list {
                let names = prefix + [safe(playlist.name)]
                if playlist.isFolder {
                    try walk(playlist.children, prefix: names)
                    continue
                }
                var relative: [String] = []
                for id in playlist.trackIDs {
                    guard let path = pathByID[id] else { continue }
                    guard volumeRoot(path) == root else {
                        skipped += 1
                        continue
                    }
                    let inside = root == "/" ? path : String(path.dropFirst(root.count))
                    relative.append(String(inside.drop { $0 == "/" }))
                }
                let file = folder.appendingPathComponent(names.joined(separator: "%%") + ".crate")
                try crateData(paths: relative).write(to: file, options: .atomic)
                crates += 1
            }
        }
        try walk(playlists, prefix: ["Clave"])
        return (crates, skipped)
    }
}
