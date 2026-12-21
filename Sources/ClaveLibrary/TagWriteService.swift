import ClaveEngine
import ClaveTags
import Foundation

/// O que aconteceu com uma faixa na hora de gravar.
public enum WriteResult: Equatable, Sendable {
    /// O arquivo foi alterado (e conferido).
    case written
    /// O arquivo já estava como devia; não foi tocado.
    case unchanged
    /// Não foi gravado; o texto diz por quê. O arquivo ficou como estava.
    case failed(String)
}

public struct WriteOutcome: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let title: String
    public let result: WriteResult
}

/// Leva para dentro dos arquivos os resultados e as edições das faixas, do jeito escolhido nos Ajustes.
public final class TagWriteService: @unchecked Sendable {
    let store: TrackStore
    let settings: SettingsStore

    public init(store: TrackStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
    }

    /// Grava uma faixa por vez, fora da linha principal. Para entre duas faixas se a tarefa for cancelada.
    public func write(
        ids: [Int64], progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async -> [WriteOutcome] {
        let options = settings.writeSettings
        let display = settings.keyDisplay
        var outcomes: [WriteOutcome] = []
        for (index, id) in ids.enumerated() {
            if Task.isCancelled { break }
            let outcome = await Task.detached(priority: .userInitiated) { self.writeOne(id, options, display) }.value
            if let outcome { outcomes.append(outcome) }
            progress(index + 1, ids.count)
        }
        return outcomes
    }

    /// Apaga, nas pastas das faixas da coleção, cópias de conferência que sobraram de uma gravação interrompida.
    @discardableResult
    public func removeLeftovers() -> Int {
        let folders = Set(((try? store.tracks(TrackFilter())) ?? []).map { $0.url.deletingLastPathComponent() })
        return folders.reduce(0) { $0 + SafeTagWriter.removeLeftovers(in: $1) }
    }

    func writeOne(_ id: Int64, _ options: WriteSettings, _ display: KeyDisplay) -> WriteOutcome? {
        guard let track = try? store.track(id: id) else { return nil }
        do {
            let url = track.url
            guard FileManager.default.fileExists(atPath: url.path) else { throw SafeWriteError.fileMissing }
            let current = try TagFile.read(url: url)
            let stamp = TagPlanner.stamp(key: track.key, bpm: track.bpm, energy: track.energy, settings: options, display: display)
            let last = try store.lastWrite(for: id)
            let changes = TagPlanner.changes(
                for: track, current: current, settings: options, display: display,
                previousStamp: last?.stamp, previousPosition: last?.position
            ) { original in
                guard let key = track.key else { return nil }
                let text = TagPlanner.keyText(key, display: display == .name ? .name : .code, leadingZero: options.leadingZero)
                return CoverRenderer.render(original: original, key: key, keyText: text, energy: track.energy, style: options.coverStyle)
            }
            if changes.isEmpty {
                try store.markWritten(id: id, written: nil, stamp: stamp, position: options.position, artwork: nil)
                return WriteOutcome(id: id, title: track.title, result: .unchanged)
            }
            let written = try SafeTagWriter.apply(changes, to: url)
            var thumbnail: Data?
            if changes.artwork != .keep { thumbnail = written.artwork.flatMap(MetadataReader.thumbnail) ?? Data() }
            try store.markWritten(id: id, written: changes, stamp: stamp, position: options.position, artwork: thumbnail)
            return WriteOutcome(id: id, title: track.title, result: .written)
        } catch {
            return WriteOutcome(id: id, title: track.title, result: .failed(tagUserMessage(for: error)))
        }
    }
}
