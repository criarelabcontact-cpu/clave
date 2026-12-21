import ClaveEngine
import Foundation

/// Completa os acordes das faixas analisadas antes de o app saber achá-los, sem refazer a análise inteira.
public enum ChordBackfill {
    /// Devolve quantas faixas ganharam acordes. Só lê os arquivos de música.
    @discardableResult
    public static func run(
        store: TrackStore, isCancelled: () -> Bool = { false }, onProgress: (Int) -> Void = { _ in }
    ) -> Int {
        guard let ids = try? store.idsMissingChords() else { return 0 }
        var done = 0
        for id in ids {
            if isCancelled() { break }
            guard let track = try? store.track(id: id), let analysis = try? store.analysis(for: id) else { continue }
            // Arquivo fora do lugar (HD desligado): fica para a próxima abertura do app.
            guard FileManager.default.fileExists(atPath: track.path) else { continue }
            guard let audio = try? AudioDecoder.decodeMono(url: track.url) else {
                // Arquivo que não abre mais: marca como "sem acordes" para não tentar toda vez.
                try? store.saveChords([], for: id)
                continue
            }
            let events = ChordDetector.detect(samples: audio.samples, sampleRate: audio.sampleRate, tempo: analysis.tempo)
            guard (try? store.saveChords(events, for: id)) != nil else { continue }
            done += 1
            onProgress(done)
        }
        return done
    }
}
