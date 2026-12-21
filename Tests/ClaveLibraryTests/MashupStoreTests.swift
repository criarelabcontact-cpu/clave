import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

struct MashupStoreTests {
    /// Um banco com três faixas analisadas.
    static func library() throws -> (tracks: TrackStore, mashups: MashupStore, ids: [Int64]) {
        let database = try Database.inMemory()
        let tracks = TrackStore(db: database)
        let ids = try ["Âncora", "Parceira", "Terceira"].map { try addTrack(tracks, $0, analysis: sampleAnalysis()).id }
        return (tracks, MashupStore(db: database), ids)
    }

    @Test func savingTheSamePairTwiceKeepsOneRowAndTheRating() throws {
        let (_, mashups, ids) = try Self.library()
        let first = try mashups.save(trackA: ids[0], trackB: ids[1], shiftA: 0, shiftB: 1, masterBPM: 124)
        try mashups.setRating(4, for: first)
        let second = try mashups.save(trackA: ids[0], trackB: ids[1], shiftA: -1, shiftB: 2, masterBPM: 126)

        #expect(first == second)
        #expect(try mashups.count() == 1)
        let saved = try #require(try mashups.all().first)
        #expect(saved.trackA.title == "Âncora")
        #expect(saved.trackB.title == "Parceira")
        #expect(saved.rating == 4)
        #expect(saved.shiftA == -1)
        #expect(saved.shiftB == 2)
        #expect(saved.masterBPM == 126)
        // O par invertido é outro mashup: a âncora muda.
        try mashups.save(trackA: ids[1], trackB: ids[0], shiftA: 0, shiftB: 0, masterBPM: nil)
        #expect(try mashups.count() == 2)
        #expect(try mashups.all().first { $0.trackA.id == ids[1] }?.masterBPM == nil)
    }

    @Test func ratingIsClamped() throws {
        let (_, mashups, ids) = try Self.library()
        let id = try mashups.save(trackA: ids[0], trackB: ids[1], shiftA: 0, shiftB: 0, masterBPM: nil)
        try mashups.setRating(9, for: id)
        #expect(try mashups.all().first?.rating == 5)
        try mashups.setRating(-2, for: id)
        #expect(try mashups.all().first?.rating == 0)
    }

    @Test func removingATrackRemovesItsMashups() throws {
        let (tracks, mashups, ids) = try Self.library()
        try mashups.save(trackA: ids[0], trackB: ids[1], shiftA: 0, shiftB: 0, masterBPM: nil)
        let kept = try mashups.save(trackA: ids[0], trackB: ids[2], shiftA: 0, shiftB: 0, masterBPM: nil)
        try tracks.remove(ids: [ids[1]])
        #expect(try mashups.all().map(\.id) == [kept])
        try mashups.remove(ids: [kept])
        #expect(try mashups.count() == 0)
        // Salvar com uma faixa que não existe não deixa linha solta.
        #expect(throws: (any Error).self) { try mashups.save(trackA: ids[0], trackB: 9_999, shiftA: 0, shiftB: 0, masterBPM: nil) }
        #expect(try mashups.count() == 0)
    }

    @Test func mashupsComeNewestFirst() throws {
        let (_, mashups, ids) = try Self.library()
        let old = try mashups.save(trackA: ids[0], trackB: ids[1], shiftA: 0, shiftB: 0, masterBPM: nil, now: Date(timeIntervalSince1970: 1_000))
        let new = try mashups.save(trackA: ids[0], trackB: ids[2], shiftA: 0, shiftB: 0, masterBPM: nil, now: Date(timeIntervalSince1970: 2_000))
        #expect(try mashups.all().map(\.id) == [new, old])
        // Salvar de novo o par antigo não o traz para cima: a data é a da primeira vez.
        try mashups.save(trackA: ids[0], trackB: ids[1], shiftA: 1, shiftB: 0, masterBPM: nil, now: Date(timeIntervalSince1970: 3_000))
        #expect(try mashups.all().map(\.id) == [new, old])
    }
}
