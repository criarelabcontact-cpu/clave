import AVFoundation
import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

struct ChordLibraryTests {
    static let am = Chord(root: 9, isMinor: true)
    static let f = Chord(root: 5, isMinor: false)
    static let c = Chord(root: 0, isMinor: false)
    static let g = Chord(root: 7, isMinor: false)
    static let loop = [am, f, c, g]

    /// Lá menor, Fá, Dó e Sol, cada um por 2 s, três voltas: os eventos como a análise os guarda.
    static func loopEvents() -> [ChordEvent] {
        (0..<12).map { ChordEvent(time: Double($0) * 2, chord: loop[$0 % 4]) }
    }

    static func analysis(chords: [ChordEvent]?, bpm: Double = 120) -> TrackAnalysis {
        let base = sampleAnalysis(bpm: bpm)
        return TrackAnalysis(
            fileDuration: base.fileDuration, analyzedSeconds: base.analyzedSeconds, tempo: base.tempo, key: base.key,
            energy: base.energy, cues: base.cues, segmentEnergies: base.segmentEnergies, quality: base.quality,
            waveform: base.waveform, chords: chords)
    }

    /// Um WAV com a volta Lá menor, Fá, Dó, Sol (2 s cada), para a detecção ter o que achar.
    static func writeLoop(in folder: URL, name: String = "volta.wav") throws -> URL {
        let sampleRate = 22_050.0
        let notes: [[Int]] = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
        let per = Int(2 * sampleRate)
        var samples = [Float](repeating: 0, count: per * 12)
        for turn in 0..<12 {
            for note in notes[turn % 4] {
                let frequency = 440 * pow(2, (Double(note) - 69) / 12)
                for harmonic in 1...4 {
                    let step = 2 * Double.pi * frequency * Double(harmonic) / sampleRate
                    for index in 0..<per { samples[turn * per + index] += Float(0.15 / Double(harmonic) * sin(step * Double(index))) }
                }
            }
        }
        let url = folder.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
        return url
    }

    static func add(_ store: TrackStore, path: String, analysis: TrackAnalysis) throws -> Int64 {
        var metadata = FileMetadata()
        metadata.title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let id = try #require(try store.add(path: path, metadata: metadata, duration: 24)).id
        try store.saveAnalysis(analysis, for: id)
        return id
    }

    @Test func migrationKeepsOldDataAndAddsTheNewPieces() throws {
        let folder = try TestAudio.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("antigo.sqlite")
        var id: Int64 = 0
        do {
            // Um banco como a fase 3 deixou: faixa analisada, sem acordes.
            let old = try Database(url: url, schemaVersion: 2)
            id = try old.run { connection in
                try connection.execute(
                    """
                    INSERT INTO track (path, title, search_text, duration, format, added_at, state, bpm, key_index, energy, cue_count, analysis_json)
                    VALUES ('/musicas/antiga.mp3', 'Antiga', 'antiga', 180, 'mp3', 1000, 'ready', 124, 21, 6, 3, ?)
                    """,
                    [.blob(try JSONEncoder().encode(sampleAnalysis()))])
                return connection.lastInsertRowID
            }
        }
        let database = try Database(url: url)
        let store = TrackStore(db: database)
        let track = try #require(try store.track(id: id))
        #expect(track.title == "Antiga")
        #expect(track.bpm == 124)
        #expect(track.chordLoop.isEmpty)
        #expect(track.chordBeats == nil)
        #expect(try store.idsMissingChords() == [id])
        #expect(try store.analysis(for: id)?.cues.count == 3)
        #expect(try MashupStore(db: database).all().isEmpty)
    }

    @Test func savingAnalysisFillsChordColumns() throws {
        let store = try makeStore()
        let withLoop = try Self.add(store, path: "/musicas/volta.mp3", analysis: Self.analysis(chords: Self.loopEvents()))
        let noLoop = try Self.add(store, path: "/musicas/semvolta.mp3", analysis: Self.analysis(chords: []))
        let old = try Self.add(store, path: "/musicas/velha.mp3", analysis: Self.analysis(chords: nil))

        let track = try #require(try store.track(id: withLoop))
        #expect(track.chordLoop == Self.loop)
        #expect(track.chordBeats == 4)
        #expect(try store.track(id: noLoop)?.chordLoop == [])
        #expect(try store.track(id: noLoop)?.chordBeats == nil)
        // Só a análise sem o campo de acordes fica na fila para completar.
        #expect(try store.idsMissingChords() == [old])
        // E a lista de faixas traz os mesmos dados.
        #expect(try store.tracks(TrackFilter()).first { $0.id == withLoop }?.chordLoop == Self.loop)
    }

    @Test func oldAnalysesAreBackfilledWithoutBecomingPending() throws {
        let folder = try TestAudio.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        let id = try Self.add(store, path: try Self.writeLoop(in: folder).path, analysis: Self.analysis(chords: nil))
        try store.markWritten(id: id, written: nil, stamp: "", artwork: nil)
        #expect(try store.track(id: id)?.pendingWrite == false)

        var steps: [Int] = []
        #expect(ChordBackfill.run(store: store, onProgress: { steps.append($0) }) == 1)

        let track = try #require(try store.track(id: id))
        #expect(track.chordLoop == Self.loop)
        #expect(track.chordBeats == 4)
        #expect(track.pendingWrite == false)
        #expect(track.state == .ready)
        #expect(try store.analysis(for: id)?.chords?.compactMap(\.chord).prefix(4) == [Self.am, Self.f, Self.c, Self.g])
        #expect(try store.analysis(for: id)?.cues.count == 3)
        #expect(try store.idsMissingChords().isEmpty)
        #expect(steps == [1])
        // Rodar de novo não tem mais o que fazer.
        #expect(ChordBackfill.run(store: store) == 0)
    }

    @Test func backfillSkipsMissingFilesAndGivesUpOnUnreadableOnes() throws {
        let folder = try TestAudio.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        let missing = try Self.add(store, path: folder.appendingPathComponent("sumiu.wav").path, analysis: Self.analysis(chords: nil))
        let broken = try TestAudio.touch("quebrado.wav", in: folder)
        let unreadable = try Self.add(store, path: broken.path, analysis: Self.analysis(chords: nil))

        #expect(ChordBackfill.run(store: store) == 0)
        // O arquivo que sumiu (HD desligado) fica para a próxima vez; o ilegível não é tentado de novo.
        #expect(try store.idsMissingChords() == [missing])
        #expect(try store.track(id: unreadable)?.chordLoop == [])
        #expect(try store.track(id: unreadable)?.state == .ready)

        // Parar no meio não mexe em nada.
        let other = try Self.add(store, path: try Self.writeLoop(in: folder).path, analysis: Self.analysis(chords: nil))
        #expect(ChordBackfill.run(store: store, isCancelled: { true }) == 0)
        #expect(try store.idsMissingChords() == [missing, other])
    }

    @Test func replacingCuesKeepsChords() throws {
        let store = try makeStore()
        let id = try Self.add(store, path: "/musicas/volta.mp3", analysis: Self.analysis(chords: Self.loopEvents()))
        try store.replaceCues([CuePoint(time: 4, name: "", isAutomatic: false)], segmentEnergies: [5], for: id)
        #expect(try store.analysis(for: id)?.chords == Self.loopEvents())
        #expect(try store.track(id: id)?.chordLoop == Self.loop)
    }

    @Test func dynamicListMatchesKeyAndEnergy() throws {
        let store = try makeStore()
        let reference = try addTrack(store, "Referência", analysis: sampleAnalysis(key: "8A", energy: 6))
        let same = try addTrack(store, "Mesmo tom", analysis: sampleAnalysis(key: "8A", energy: 6))
        let neighbor = try addTrack(store, "Vizinha", analysis: sampleAnalysis(key: "9A", energy: 7))
        let relative = try addTrack(store, "Relativo", analysis: sampleAnalysis(key: "8B", energy: 5))
        let tooStrong = try addTrack(store, "Forte demais", analysis: sampleAnalysis(key: "7A", energy: 8))
        try addTrack(store, "Outro tom", analysis: sampleAnalysis(key: "3A", energy: 6))
        try addTrack(store, "Na fila")

        var filter = TrackFilter()
        filter.list = .dynamic
        filter.reference = DynamicReference(trackID: reference.id, key: MusicalKey(code: "8A")!, energy: 6)
        #expect(Set(try store.tracks(filter).map(\.id)) == [same.id, neighbor.id, relative.id])
        #expect(try store.dynamicCount(filter.reference) == 3)

        // Sem energia na referência, vale só o tom.
        let keyOnly = DynamicReference(trackID: reference.id, key: MusicalKey(code: "8A")!, energy: nil)
        #expect(try store.dynamicCount(keyOnly) == 4)
        filter.reference = keyOnly
        #expect(try store.tracks(filter).contains { $0.id == tooStrong.id })

        // A busca e os filtros continuam valendo por cima.
        filter.search = "vizinha"
        #expect(try store.tracks(filter).map(\.id) == [neighbor.id])
    }

    @Test func dynamicListWithoutReferenceIsEmpty() throws {
        let store = try makeStore()
        try addTrack(store, "Uma", analysis: sampleAnalysis())
        var filter = TrackFilter()
        filter.list = .dynamic
        #expect(try store.tracks(filter).isEmpty)
        #expect(try store.dynamicCount(nil) == 0)
        // A lista de mashups tem tela própria: aqui não vem faixa nenhuma.
        filter.list = .mashups
        #expect(try store.tracks(filter).isEmpty)
    }
}
