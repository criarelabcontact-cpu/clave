import ClaveEngine
import ClaveLibrary
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

/// Apaga a pasta de um teste quando a coleção de teste sai de cena. Sem isto, cada rodada da suíte
/// deixava mais de 1 GB na pasta temporária do Mac.
final class FolderCleanup {
    let url: URL

    init(_ url: URL) {
        self.url = url
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Uma coleção de teste: cada título vira um arquivo de áudio numa pasta temporária, já analisado
/// (6A, 124 BPM, energia 6).
@MainActor
struct TestLibrary {
    let model: AppModel
    let ids: [Int64]
    let folder: URL
    private let cleanup: FolderCleanup

    /// `settled` = as faixas entram sem nada a gravar; senão entram como saem da análise (pendentes).
    init(titles: [String], settled: Bool = true, cueTimes: [Double] = [], mp3: Bool = false) throws {
        folder = try Fixtures.folder()
        cleanup = FolderCleanup(folder)
        let databaseURL = folder.appendingPathComponent("clave.sqlite")
        var ids: [Int64] = []
        do {
            let store = TrackStore(db: try Database(url: databaseURL))
            for (index, title) in titles.enumerated() {
                let url = mp3
                    ? try Fixtures.mp3(in: folder, name: "faixa-\(index).mp3")
                    : try Fixtures.wav(in: folder, name: "faixa-\(index).wav")
                var metadata = FileMetadata()
                metadata.title = title
                let id = try #require(try store.add(path: url.path, metadata: metadata, duration: 1)).id
                try store.saveAnalysis(Self.analysis(cueTimes: cueTimes), for: id)
                if settled { try store.markWritten(id: id, written: nil, stamp: "", artwork: nil) }
                ids.append(id)
            }
        }
        self.ids = ids
        model = try AppModel(databaseURL: databaseURL)
    }

    static func analysis(key: String = "6A", bpm: Double = 124, energy: Int = 6, cueTimes: [Double] = []) -> TrackAnalysis {
        let cues = cueTimes.enumerated().map { CuePoint(time: $1, name: "Cue \($0 + 1)", isAutomatic: true) }
        return TrackAnalysis(
            fileDuration: 1, analyzedSeconds: 1,
            tempo: TempoResult(bpm: bpm, firstBeat: 0.1, confidence: 0.9),
            key: KeyResult(key: MusicalKey(code: key)!, confidence: 0.5, tuningCents: 0),
            energy: energy, cues: cues, segmentEnergies: cues.map { _ in energy },
            quality: QualityReport(clippedFraction: 0, peakDb: -1, rmsDb: -12),
            waveform: WaveformPeaks(mins: [-0.5], maxs: [0.5]))
    }

    func track(_ index: Int) throws -> Track {
        try #require(model.tracks.first { $0.id == ids[index] })
    }

    func url(_ index: Int) throws -> URL { try track(index).url }
}

/// Uma coleção para os testes dos decks: cada faixa é um arquivo de estalos no BPM dela, já analisada
/// com o tom, o BPM, a energia e os cues pedidos. O som dos decks não vai para o alto-falante.
@MainActor
struct DeckLibrary {
    struct Spec {
        var title: String
        var key: String? = "6A"
        var bpm: Double? = 124
        var energy: Int? = 6
        var seconds = 30.0
        var cues: [Double] = []
        var firstBeat = 0.0
        /// O arquivo não existe (HD desligado).
        var missing = false
        /// `false` = a faixa entrou na coleção e ainda está na fila de análise.
        var analysed = true
    }

    let model: AppModel
    let ids: [Int64]
    let folder: URL
    private let cleanup: FolderCleanup
    var decks: DecksModel { model.decks }

    /// A análise que a faixa `spec` teria.
    static func analysis(_ spec: Spec) -> TrackAnalysis {
        let cues = spec.cues.enumerated().map { CuePoint(time: $1, name: "Cue \($0 + 1)", isAutomatic: true) }
        return TrackAnalysis(
            fileDuration: spec.seconds, analyzedSeconds: spec.seconds,
            tempo: spec.bpm.map { TempoResult(bpm: $0, firstBeat: spec.firstBeat, confidence: 0.9) },
            key: spec.key.map { KeyResult(key: MusicalKey(code: $0)!, confidence: 0.5, tuningCents: 0) },
            energy: spec.energy, cues: cues, segmentEnergies: cues.map { _ in spec.energy ?? 1 },
            quality: QualityReport(clippedFraction: 0, peakDb: -1, rmsDb: -12),
            waveform: WaveformPeaks(mins: [-0.5], maxs: [0.5]), chords: [])
    }

    /// `stems` = o serviço de stems que o app de teste usa (com modelo de mentira); sem ele, o app fica sem stems.
    init(_ specs: [Spec], stems: StemService? = nil) throws {
        folder = try Fixtures.folder()
        cleanup = FolderCleanup(folder)
        let databaseURL = folder.appendingPathComponent("clave.sqlite")
        var ids: [Int64] = []
        do {
            let store = TrackStore(db: try Database(url: databaseURL))
            for (index, spec) in specs.enumerated() {
                let url = folder.appendingPathComponent("deck-\(index).wav")
                if !spec.missing {
                    let samples = spec.bpm.map { DeckSound.clicks(bpm: $0, seconds: spec.seconds, firstBeat: spec.firstBeat) }
                        ?? DeckSound.sine(330, seconds: spec.seconds)
                    try DeckSound.write([samples], sampleRate: 44_100, to: url)
                }
                var metadata = FileMetadata()
                metadata.title = spec.title
                let id = try #require(try store.add(path: url.path, metadata: metadata, duration: spec.seconds)).id
                if spec.analysed {
                    try store.saveAnalysis(Self.analysis(spec), for: id)
                    try store.markWritten(id: id, written: nil, stamp: "", artwork: nil)
                }
                ids.append(id)
            }
        }
        self.ids = ids
        model = try AppModel(databaseURL: databaseURL, offlineAudio: true, stemService: stems)
        model.decks.engine.masterVolume = 1
        model.tab = .decks
    }

    /// Dois cliques na faixa `index`, esperando o som carregar.
    func load(_ index: Int) async {
        model.activate(trackID: ids[index])
        await decks.settle()
    }

    /// Deixa passar `seconds` de som e atualiza as posições.
    @discardableResult
    func play(_ seconds: Double) throws -> (left: [Float], right: [Float]) {
        let out = try decks.engine.renderOffline(seconds: seconds)
        decks.engine.refresh()
        return out
    }

    /// A distância, em quadros, entre as batidas do deck A e as do deck B nos próximos `seconds`,
    /// ouvindo um deck de cada vez (o crossfader isola cada um) não dá: os dois saem somados. Por isso
    /// o teste confere o resultado somado: a cada batida mestre tem de haver um só estalo, e não dois.
    func doubledBeats(_ seconds: Double, master: Double) throws -> Int {
        let out = try play(seconds).left
        // Dois estalos de 10 ms a menos de 5 ms um do outro se somam num só; afastados, viram dois picos.
        let onsets = DeckSound.onsets(out, threshold: 0.15, quiet: 0.02)
        let beat = 60 / master * 44_100
        return zip(onsets.dropFirst(), onsets).filter { Double($0 - $1) < beat * 0.5 }.count
    }
}
