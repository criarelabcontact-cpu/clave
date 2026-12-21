import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

// MARK: - Apoio

func makeStore() throws -> TrackStore {
    TrackStore(db: try Database.inMemory())
}

func sampleAnalysis(
    bpm: Double? = 124, key: String? = "8A", energy: Int? = 6, cueTimes: [Double] = [0, 32, 64],
    clipped: Bool = false, duration: Double = 200
) -> TrackAnalysis {
    let cues = cueTimes.enumerated().map { CuePoint(time: $1, name: "Cue \($0 + 1)", isAutomatic: true) }
    return TrackAnalysis(
        fileDuration: duration, analyzedSeconds: duration,
        tempo: bpm.map { TempoResult(bpm: $0, firstBeat: 0.1, confidence: 0.9) },
        key: key.map { KeyResult(key: MusicalKey(code: $0)!, confidence: 0.5, tuningCents: 3) },
        energy: energy, cues: cues, segmentEnergies: cues.map { _ in energy ?? 1 },
        quality: QualityReport(clippedFraction: clipped ? 0.2 : 0, peakDb: -0.5, rmsDb: -10),
        waveform: WaveformPeaks(mins: [-0.5, -0.25], maxs: [0.5, 0.25]))
}

@discardableResult
func addTrack(
    _ store: TrackStore, _ name: String, artist: String = "", genre: String = "", comment: String = "",
    analysis: TrackAnalysis? = nil, now: Date = .now
) throws -> Track {
    var metadata = FileMetadata()
    metadata.title = name
    metadata.artist = artist
    metadata.genre = genre
    metadata.comment = comment
    let track = try #require(try store.add(path: "/musicas/\(name).mp3", metadata: metadata, duration: 180, now: now))
    if let analysis { try store.saveAnalysis(analysis, for: track.id) }
    return try #require(try store.track(id: track.id))
}

// MARK: - Testes

@Test func addingTheSamePathTwiceKeepsOneTrack() throws {
    let store = try makeStore()
    #expect(try store.add(path: "/m/a.mp3", metadata: FileMetadata(), duration: 10) != nil)
    #expect(try store.add(path: "/m/a.mp3", metadata: FileMetadata(), duration: 10) == nil)
    #expect(try store.counts().all == 1)
}

@Test func newTrackStartsQueuedWithItsMetadata() throws {
    let store = try makeStore()
    var metadata = FileMetadata()
    metadata.title = "Faixa"
    metadata.artist = "Artista"
    metadata.album = "Disco"
    metadata.genre = "House"
    metadata.comment = "nota"
    metadata.artwork = Data([1, 2, 3])
    let track = try #require(try store.add(path: "/m/Faixa.FLAC", metadata: metadata, duration: 123.5))
    #expect(track.state == .queued)
    #expect(track.title == "Faixa" && track.artist == "Artista" && track.album == "Disco")
    #expect(track.genre == "House" && track.comment == "nota")
    #expect(track.format == "flac")
    #expect(track.duration == 123.5)
    #expect(track.bpm == nil && track.key == nil && track.energy == nil && track.cueCount == 0)
    #expect(try store.artwork(for: track.id) == Data([1, 2, 3]))
    #expect(try store.counts().queue == 1)
}

@Test func emptyTitleFallsBackToTheFileName() throws {
    let store = try makeStore()
    let track = try #require(try store.add(path: "/m/Minha Faixa.wav", metadata: FileMetadata(), duration: 1))
    #expect(track.title == "Minha Faixa")
}

@Test func searchIgnoresCaseAndAccents() throws {
    let store = try makeStore()
    try addTrack(store, "Um", artist: "João Gilberto")
    try addTrack(store, "Dois", artist: "Maria")
    var filter = TrackFilter()
    filter.search = "joao"
    #expect(try store.tracks(filter).map(\.title) == ["Um"])
    filter.search = "MARIA"
    #expect(try store.tracks(filter).map(\.title) == ["Dois"])
    filter.search = "100%"          // caracteres especiais do LIKE não podem virar curinga
    #expect(try store.tracks(filter).isEmpty)
}

@Test func filtersByKeyBpmEnergyAndGenre() throws {
    let store = try makeStore()
    try addTrack(store, "A", genre: "House", analysis: sampleAnalysis(bpm: 124, key: "8A", energy: 7))
    try addTrack(store, "B", genre: "Techno", analysis: sampleAnalysis(bpm: 128, key: "8A", energy: 8))
    try addTrack(store, "C", genre: "House", analysis: sampleAnalysis(bpm: 122, key: "9B", energy: 7))

    var byKey = TrackFilter()
    byKey.keys = [MusicalKey(code: "8A")!]
    #expect(Set(try store.tracks(byKey).map(\.title)) == ["A", "B"])

    var byBpm = TrackFilter()
    byBpm.bpmRange = 120...125
    #expect(Set(try store.tracks(byBpm).map(\.title)) == ["A", "C"])

    var byEnergy = TrackFilter()
    byEnergy.energies = [7]
    #expect(Set(try store.tracks(byEnergy).map(\.title)) == ["A", "C"])

    var byGenre = TrackFilter()
    byGenre.genres = ["House"]
    #expect(Set(try store.tracks(byGenre).map(\.title)) == ["A", "C"])

    var combined = TrackFilter()
    combined.keys = [MusicalKey(code: "8A")!]
    combined.genres = ["House"]
    combined.energies = [7]
    combined.bpmRange = 120...125
    #expect(try store.tracks(combined).map(\.title) == ["A"])
}

@Test func sortsByKeyInWheelOrderWithMissingKeysLast() throws {
    let store = try makeStore()
    try addTrack(store, "t12B", analysis: sampleAnalysis(key: "12B"))
    try addTrack(store, "semTom")
    try addTrack(store, "t1B", analysis: sampleAnalysis(key: "1B"))
    try addTrack(store, "t2A", analysis: sampleAnalysis(key: "2A"))
    try addTrack(store, "t1A", analysis: sampleAnalysis(key: "1A"))

    let ascending = try store.tracks(TrackFilter(), sort: .key, ascending: true).map { $0.key?.code }
    #expect(ascending == ["1A", "1B", "2A", "12B", nil])
    let descending = try store.tracks(TrackFilter(), sort: .key, ascending: false).map { $0.key?.code }
    #expect(descending == ["12B", "2A", "1B", "1A", nil])
}

@Test func sortsByBpmAndTitle() throws {
    let store = try makeStore()
    try addTrack(store, "banana", analysis: sampleAnalysis(bpm: 128))
    try addTrack(store, "Abacaxi", analysis: sampleAnalysis(bpm: 120))
    try addTrack(store, "caju")
    #expect(try store.tracks(TrackFilter(), sort: .bpm, ascending: true).map(\.title) == ["Abacaxi", "banana", "caju"])
    #expect(try store.tracks(TrackFilter(), sort: .bpm, ascending: false).map(\.title) == ["banana", "Abacaxi", "caju"])
    #expect(try store.tracks(TrackFilter(), sort: .title, ascending: true).map(\.title) == ["Abacaxi", "banana", "caju"])
}

@Test func savedAnalysisComesBackAndFillsTheTrack() throws {
    let store = try makeStore()
    let analysis = sampleAnalysis(bpm: 126, key: "6A", energy: 8, cueTimes: [0, 30, 60, 90], clipped: true, duration: 245)
    let track = try addTrack(store, "X", analysis: analysis)
    #expect(try store.analysis(for: track.id) == analysis)
    #expect(track.state == .ready)
    #expect(track.bpm == 126)
    #expect(track.key?.code == "6A")
    #expect(track.energy == 8)
    #expect(track.cueCount == 4)
    #expect(track.needsImprovement)
    #expect(track.duration == 245)
    #expect(try store.cues(for: track.id) == analysis.cues)
}

@Test func emptyAnalysisLeavesValuesEmpty() throws {
    let store = try makeStore()
    let track = try addTrack(store, "mudo", analysis: sampleAnalysis(bpm: nil, key: nil, energy: nil, cueTimes: []))
    #expect(track.state == .ready)
    #expect(track.bpm == nil && track.key == nil && track.energy == nil && track.cueCount == 0)
}

@Test func recentCountsOnlyTheLastThirtyDays() throws {
    let store = try makeStore()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    try addTrack(store, "antiga", now: now.addingTimeInterval(-40 * 86_400))
    try addTrack(store, "nova", now: now)
    #expect(try store.counts(now: now).recent == 1)
    var filter = TrackFilter()
    filter.list = .recent
    #expect(try store.tracks(filter, now: now).map(\.title) == ["nova"])
}

@Test func needsImprovementListsOnlyFlaggedTracks() throws {
    let store = try makeStore()
    try addTrack(store, "limpa", analysis: sampleAnalysis(clipped: false))
    try addTrack(store, "distorcida", analysis: sampleAnalysis(clipped: true))
    var filter = TrackFilter()
    filter.list = .needsImprovement
    #expect(try store.tracks(filter).map(\.title) == ["distorcida"])
    #expect(try store.counts().needsImprovement == 1)
}

@Test func replacingCuesSortsRenamesAndLimitsToEight() throws {
    let store = try makeStore()
    let track = try addTrack(store, "X", analysis: sampleAnalysis())
    let nine = (0..<9).map { CuePoint(time: Double($0) * 10, name: "x") }
    #expect(throws: TrackStoreError.tooManyCues) { try store.replaceCues(nine, segmentEnergies: [], for: track.id) }

    let unordered = [CuePoint(time: 50, name: "c"), CuePoint(time: 10, name: "a"), CuePoint(time: 30, name: "b")]
    try store.replaceCues(unordered, segmentEnergies: [5, 6, 7], for: track.id)
    let saved = try store.cues(for: track.id)
    #expect(saved.map(\.time) == [10, 30, 50])
    #expect(saved.map(\.name) == ["Cue 1", "Cue 2", "Cue 3"])
    #expect(saved.map(\.id) == [unordered[1].id, unordered[2].id, unordered[0].id])
    #expect(try store.track(id: track.id)?.cueCount == 3)
    #expect(try store.analysis(for: track.id)?.segmentEnergies == [5, 6, 7])
}

@Test func replacingCuesOfAnUnanalyzedTrackFails() throws {
    let store = try makeStore()
    let track = try addTrack(store, "X")
    #expect(throws: TrackStoreError.notAnalyzed) {
        try store.replaceCues([CuePoint(time: 1, name: "a")], segmentEnergies: [1], for: track.id)
    }
}

@Test func interruptedTracksGoBackToTheQueue() throws {
    let store = try makeStore()
    let track = try addTrack(store, "X")
    try store.setState(.analyzing, for: track.id)
    try store.requeueInterrupted()
    #expect(try store.track(id: track.id)?.state == .queued)
}

@Test func failedTrackKeepsItsMessageAndLeavesTheQueue() throws {
    let store = try makeStore()
    let track = try addTrack(store, "X")
    try store.setState(.failed, for: track.id, error: "x")
    let reloaded = try #require(try store.track(id: track.id))
    #expect(reloaded.state == .failed)
    #expect(reloaded.errorMessage == "x")
    var filter = TrackFilter()
    filter.list = .queue
    #expect(try store.tracks(filter).isEmpty)
    #expect(try store.counts().queue == 0)
}

@Test func ratingIsClampedToFiveStars() throws {
    let store = try makeStore()
    let track = try addTrack(store, "X")
    try store.setRating(9, for: track.id)
    #expect(try store.track(id: track.id)?.rating == 5)
    try store.setRating(-2, for: track.id)
    #expect(try store.track(id: track.id)?.rating == 0)
}

@Test func genresAreListedOnceInOrder() throws {
    let store = try makeStore()
    try addTrack(store, "a", genre: "Techno")
    try addTrack(store, "b", genre: "House")
    try addTrack(store, "c", genre: "House")
    try addTrack(store, "d")
    #expect(try store.genres() == ["House", "Techno"])
}

@Test func removingATrackDoesNotTouchOthers() throws {
    let store = try makeStore()
    let a = try addTrack(store, "a")
    try addTrack(store, "b")
    try store.remove(ids: [a.id])
    #expect(try store.tracks(TrackFilter()).map(\.title) == ["b"])
    #expect(try store.track(id: a.id) == nil)
}

@Test func databaseOnDiskSurvivesReopening() throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("clave-db-\(UUID().uuidString)")
        .appendingPathComponent("clave.sqlite")
    let analysis = sampleAnalysis(bpm: 130, key: "11B", energy: 9)
    var id: Int64 = 0
    do {
        let store = TrackStore(db: try Database(url: url))
        id = try addTrack(store, "persistente", analysis: analysis).id
    }
    let reopened = TrackStore(db: try Database(url: url))
    #expect(try reopened.track(id: id)?.title == "persistente")
    #expect(try reopened.analysis(for: id) == analysis)
    #expect(try reopened.counts().all == 1)
}
