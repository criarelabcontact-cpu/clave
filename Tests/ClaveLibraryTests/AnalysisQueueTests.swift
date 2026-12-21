import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

/// Cria `count` faixas apontando para arquivos que existem no disco.
private func storeWithTracks(_ count: Int) throws -> (store: TrackStore, ids: [Int64], folder: URL) {
    let folder = try TestAudio.temporaryFolder()
    let store = TrackStore(db: try Database.inMemory())
    var ids: [Int64] = []
    for index in 0..<count {
        let url = try TestAudio.touch("faixa\(index).mp3", in: folder)
        ids.append(try #require(try store.add(path: url.path, metadata: FileMetadata(), duration: 10)).id)
    }
    return (store, ids, folder)
}

private func eventsUntilIdle(_ queue: AnalysisQueue) async -> [AnalysisEvent] {
    var events: [AnalysisEvent] = []
    for await event in queue.events {
        events.append(event)
        if event == .idle { break }
    }
    return events
}

@Test func analyzesEveryQueuedTrack() async throws {
    let (store, ids, _) = try storeWithTracks(3)
    let queue = AnalysisQueue(store: store) { _, _ in sampleAnalysis() }
    await queue.enqueue(ids)
    let events = await eventsUntilIdle(queue)

    for id in ids { #expect(try store.track(id: id)?.state == .ready) }
    #expect(events.filter { if case .started = $0 { return true } else { return false } }.count == 3)
    #expect(events.filter { if case .finished = $0 { return true } else { return false } }.count == 3)
    #expect(events.last == .idle)
    #expect(events.filter { $0 == .idle }.count == 1)
    #expect(await queue.pendingCount == 0)
}

@Test func oneBadFileDoesNotStopTheQueue() async throws {
    let (store, ids, _) = try storeWithTracks(3)
    let badPath = try #require(try store.track(id: ids[1])).path
    let queue = AnalysisQueue(store: store) { url, _ in
        if url.path == badPath { throw AudioDecodeError.unreadable }
        return sampleAnalysis()
    }
    await queue.enqueue(ids)
    let events = await eventsUntilIdle(queue)

    #expect(try store.track(id: ids[0])?.state == .ready)
    #expect(try store.track(id: ids[2])?.state == .ready)
    let failed = try #require(try store.track(id: ids[1]))
    #expect(failed.state == .failed)
    #expect(failed.errorMessage == "Não consegui ler este arquivo de áudio.")
    #expect(events.contains(.failed(ids[1], "Não consegui ler este arquivo de áudio.")))
}

@Test func neverRunsMoreThanTheLimitAtOnce() async throws {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var current = 0
        private(set) var peak = 0
        func enter() { lock.lock(); current += 1; peak = max(peak, current); lock.unlock() }
        func leave() { lock.lock(); current -= 1; lock.unlock() }
    }
    let counter = Counter()
    let (store, ids, _) = try storeWithTracks(6)
    let queue = AnalysisQueue(store: store, maxConcurrent: 2) { _, _ in
        counter.enter()
        Thread.sleep(forTimeInterval: 0.05)
        counter.leave()
        return sampleAnalysis()
    }
    await queue.enqueue(ids)
    _ = await eventsUntilIdle(queue)
    #expect(counter.peak == 2)
}

@Test func missingFileFailsWithAClearMessage() async throws {
    let (store, ids, folder) = try storeWithTracks(1)
    try FileManager.default.removeItem(at: folder)
    let queue = AnalysisQueue(store: store) { _, _ in sampleAnalysis() }
    await queue.enqueue(ids)
    _ = await eventsUntilIdle(queue)
    let track = try #require(try store.track(id: ids[0]))
    #expect(track.state == .failed)
    #expect(track.errorMessage == "Arquivo não encontrado.")
}

@Test func resumeFinishesWhatWasLeftBehind() async throws {
    let (store, ids, _) = try storeWithTracks(2)
    try store.setState(.analyzing, for: ids[0])          // o app fechou no meio desta
    let queue = AnalysisQueue(store: store) { _, _ in sampleAnalysis() }
    try await queue.resumePending()
    _ = await eventsUntilIdle(queue)
    #expect(try store.track(id: ids[0])?.state == .ready)
    #expect(try store.track(id: ids[1])?.state == .ready)
}

@Test func enqueueingTheSameTrackTwiceAnalyzesItOnce() async throws {
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var count = 0
        func add() { lock.lock(); count += 1; lock.unlock() }
    }
    let calls = Calls()
    let (store, ids, _) = try storeWithTracks(1)
    let queue = AnalysisQueue(store: store, maxConcurrent: 1) { _, _ in
        calls.add()
        Thread.sleep(forTimeInterval: 0.05)
        return sampleAnalysis()
    }
    await queue.enqueue(ids + ids)
    await queue.enqueue(ids)
    _ = await eventsUntilIdle(queue)
    #expect(calls.count == 1)
}

@Test func realAnalyzerRunsThroughTheQueue() async throws {
    let folder = try TestAudio.temporaryFolder()
    let url = try TestAudio.writeWav(named: "tom.wav", in: folder, seconds: 10)
    let store = TrackStore(db: try Database.inMemory())
    let summary = try await Importer.importFiles([url], into: store)
    let queue = AnalysisQueue(store: store)
    await queue.enqueue(summary.added)
    _ = await eventsUntilIdle(queue)
    let track = try #require(try store.track(id: summary.added[0]))
    #expect(track.state == .ready)
    #expect(track.energy != nil)
    #expect(try store.analysis(for: track.id)?.waveform.maxs.count == 1_200)
}

@Test func reanalysisReceivesOnlyTheHandMadeCues() async throws {
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var cues: [CuePoint] = []
        func set(_ value: [CuePoint]) { lock.lock(); cues = value; lock.unlock() }
    }
    let seen = Seen()
    let (store, ids, _) = try storeWithTracks(1)
    try store.saveAnalysis(sampleAnalysis(cueTimes: [0, 32]), for: ids[0])
    let automatic = try store.cues(for: ids[0])
    let mine = CuePoint(time: 50, name: "meu", isAutomatic: false)
    try store.replaceCues(automatic + [mine], segmentEnergies: [5, 5, 5], for: ids[0])

    try store.setState(.queued, for: ids[0])
    let queue = AnalysisQueue(store: store) { _, keeping in
        seen.set(keeping)
        return sampleAnalysis()
    }
    await queue.enqueue(ids)
    _ = await eventsUntilIdle(queue)
    #expect(seen.cues.map(\.id) == [mine.id])
    #expect(seen.cues.first?.time == 50)
}
