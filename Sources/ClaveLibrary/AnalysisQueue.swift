import ClaveLanguage
import ClaveEngine
import Foundation

public enum AnalysisEvent: Sendable, Equatable {
    case started(Int64)
    case finished(Int64)
    case failed(Int64, String)
    /// A fila esvaziou.
    case idle
}

/// Analisa as faixas em segundo plano, poucas de cada vez, sem parar quando uma falha.
public actor AnalysisQueue {
    private let store: TrackStore
    private let maxConcurrent: Int
    private let analyze: @Sendable (URL, [CuePoint]) throws -> TrackAnalysis
    private var pending: [Int64] = []
    private var active = Set<Int64>()
    private let continuation: AsyncStream<AnalysisEvent>.Continuation

    /// Avisos de começo, fim e falha de cada faixa. Um só ouvinte.
    public nonisolated let events: AsyncStream<AnalysisEvent>

    private static let workQueue = DispatchQueue(label: "clave.analysis", qos: .utility, attributes: .concurrent)

    public init(
        store: TrackStore,
        maxConcurrent: Int = 2,
        analyze: @escaping @Sendable (URL, [CuePoint]) throws -> TrackAnalysis = {
            try Analyzer.analyze(url: $0, keeping: $1)
        }
    ) {
        self.store = store
        self.maxConcurrent = max(1, maxConcurrent)
        self.analyze = analyze
        (events, continuation) = AsyncStream.makeStream(of: AnalysisEvent.self)
    }

    /// Faixas esperando mais as que estão sendo analisadas agora.
    public var pendingCount: Int { pending.count + active.count }

    public func enqueue(_ ids: [Int64]) {
        for id in ids where !active.contains(id) && !pending.contains(id) {
            pending.append(id)
        }
        pump()
    }

    /// Ao abrir o app: o que ficou pela metade volta para a fila, junto com o que já esperava.
    public func resumePending() throws {
        try store.requeueInterrupted()
        enqueue(try store.queuedIDs())
    }

    private func pump() {
        while active.count < maxConcurrent, !pending.isEmpty {
            let id = pending.removeFirst()
            active.insert(id)
            continuation.yield(.started(id))
            let store = store, analyze = analyze
            Self.workQueue.async {
                let event = Self.process(id, store: store, analyze: analyze)
                Task { await self.finish(id, event) }
            }
        }
    }

    private func finish(_ id: Int64, _ event: AnalysisEvent) {
        active.remove(id)
        continuation.yield(event)
        if pending.isEmpty && active.isEmpty {
            continuation.yield(.idle)
        } else {
            pump()
        }
    }

    /// Roda fora do ator, porque analisar uma música leva de décimos de segundo a alguns segundos.
    private static func process(
        _ id: Int64, store: TrackStore, analyze: @Sendable (URL, [CuePoint]) throws -> TrackAnalysis
    ) -> AnalysisEvent {
        do {
            guard let track = try store.track(id: id) else {
                return .failed(id, L("A faixa foi removida da coleção."))
            }
            try store.setState(.analyzing, for: id)
            guard FileManager.default.fileExists(atPath: track.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            // Numa reanálise, os cues que o dono fez à mão seguem para a análise e voltam intactos.
            let manualCues = ((try? store.cues(for: id)) ?? []).filter { !$0.isAutomatic }
            try store.saveAnalysis(try analyze(track.url, manualCues), for: id)
            return .finished(id)
        } catch {
            let message = userMessage(for: error)
            try? store.setState(.failed, for: id, error: message)
            return .failed(id, message)
        }
    }
}
