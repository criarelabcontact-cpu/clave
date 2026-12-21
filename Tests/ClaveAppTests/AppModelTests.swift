import AVFoundation
import ClaveEngine
import ClaveLibrary
import Foundation
import Testing
@testable import ClaveApp

/// Monta uma coleção de teste com uma faixa já analisada e devolve o modelo da janela.
@MainActor
private func makeModel(seconds: Double, analysis: TrackAnalysis) throws -> (model: AppModel, id: Int64) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clave-app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let audio = folder.appendingPathComponent("faixa.wav")
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 22_050.0, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
    ]
    do {
        let file = try AVAudioFile(forWriting: audio, settings: settings)
        let count = AVAudioFrameCount(seconds * 22_050)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)!
        buffer.frameLength = count
        for i in 0..<Int(count) { buffer.floatChannelData![0][i] = Float(0.3 * sin(Double(i) * 0.06)) }
        try file.write(from: buffer)
    }
    let databaseURL = folder.appendingPathComponent("clave.sqlite")
    var id: Int64 = 0
    do {
        // A faixa entra já analisada, para a fila do modelo não ter o que fazer.
        let store = TrackStore(db: try Database(url: databaseURL))
        id = try #require(try store.add(path: audio.path, metadata: FileMetadata(), duration: seconds)).id
        try store.saveAnalysis(analysis, for: id)
    }
    return (try AppModel(databaseURL: databaseURL), id)
}

private func analysis(cueTimes: [Double], bpm: Double? = 120, analyzed: Double = 12, duration: Double = 12) -> TrackAnalysis {
    let cues = cueTimes.enumerated().map { CuePoint(time: $1, name: "Cue \($0 + 1)", isAutomatic: true) }
    return TrackAnalysis(
        fileDuration: duration, analyzedSeconds: analyzed,
        tempo: bpm.map { TempoResult(bpm: $0, firstBeat: 0, confidence: 1) },
        key: KeyResult(key: MusicalKey(code: "8A")!, confidence: 1, tuningCents: 0), energy: 5,
        cues: cues, segmentEnergies: cues.map { _ in 5 },
        quality: QualityReport(clippedFraction: 0, peakDb: -1, rmsDb: -12),
        waveform: WaveformPeaks(mins: [-0.3, -0.3], maxs: [0.3, 0.3]))
}

@MainActor
@Test func reanalysisRefreshesTheLoadedPanel() throws {
    let (model, id) = try makeModel(seconds: 12, analysis: analysis(cueTimes: [0, 4]))
    model.load(trackID: id, autoplay: false)
    #expect(model.cues.map(\.time) == [0, 4])

    // "Analisar de novo": a faixa volta para a fila e depois recebe um resultado diferente.
    try model.trackStore.setState(.queued, for: id)
    model.reload()
    #expect(!model.canEditCues)
    try model.trackStore.saveAnalysis(analysis(cueTimes: [0, 6, 9], bpm: 100), for: id)
    model.reload()
    #expect(model.cues.map(\.time) == [0, 6, 9])
    #expect(model.canEditCues)
}

@MainActor
@Test func cueCanBePlacedPastTheAnalyzedPart() throws {
    // Arquivo de 12 s do qual só os primeiros 5 s foram analisados (como num mix de mais de 20 minutos).
    let (model, id) = try makeModel(seconds: 12, analysis: analysis(cueTimes: [0], bpm: nil, analyzed: 5))
    model.load(trackID: id, autoplay: false)
    model.player.seek(to: 9)
    model.addCueAtPlayhead()
    #expect(model.cues.count == 2)
    #expect(abs((model.cues.last?.time ?? 0) - 9) < 0.05)
}

@MainActor
@Test func loadingAMissingFileShowsAMessageInsteadOfCrashing() throws {
    let (model, id) = try makeModel(seconds: 3, analysis: analysis(cueTimes: [0]))
    let path = try #require(try model.trackStore.track(id: id)).path
    try FileManager.default.removeItem(atPath: path)
    model.reload()
    model.load(trackID: id)
    #expect(model.panelMessage == "Arquivo não encontrado.")
    #expect(!model.player.hasTrack)
    #expect(model.isMissing(try #require(model.loadedTrack)))
}
