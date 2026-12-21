import AVFoundation
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveEngine

/// Os WAV temporários que sobraram deste arquivo OGG (o nome deles leva uma marca do caminho de origem).
private func leftovers(of url: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
        .filter { $0.hasPrefix(OggAudio.temporaryPrefix(for: url)) }
}

@Test func decodesOggToTheSameLengthAsTheSource() throws {
    let folder = try Fixtures.folder()
    let ogg = try Fixtures.ogg(in: folder)
    #expect(OggAudio.isOgg(ogg))
    #expect(!OggAudio.isOgg(folder.appendingPathComponent("a.mp3")))

    let wav = try OggAudio.temporaryWav(for: ogg)
    defer { try? FileManager.default.removeItem(at: wav) }
    let file = try AVAudioFile(forReading: wav)
    #expect(file.fileFormat.sampleRate == 22_050)
    #expect(file.fileFormat.channelCount == 2)
    #expect(abs(Int(file.length) - 22_050) < 600)
    #expect(abs(OggAudio.duration(url: ogg) - 1.0) < 0.05)
    #expect(OggAudio.comments(url: ogg)["TITLE"] == "Titulo OGG")
    #expect(OggAudio.comments(url: ogg)["ARTIST"] == "Artista OGG")
}

@Test func analyzerReadsOggAndCleansUp() throws {
    let ogg = try Fixtures.ogg(in: try Fixtures.folder())
    let audio = try AudioDecoder.decodeMono(url: ogg)
    #expect(abs(Double(audio.samples.count) / audio.sampleRate - 1.0) < 0.05)
    let power = audio.samples.reduce(0) { $0 + Double($1 * $1) } / Double(max(audio.samples.count, 1))
    #expect(power.squareRoot() > 0.02)

    let analysis = try Analyzer.analyze(url: ogg)
    #expect(abs(analysis.fileDuration - 1.0) < 0.05)
    #expect(!analysis.waveform.maxs.isEmpty)
    #expect(try leftovers(of: ogg).isEmpty)
}

@Test func brokenOggIsReportedAndLeavesNoTemporaryFile() throws {
    let folder = try Fixtures.folder()
    let garbage = folder.appendingPathComponent("lixo.ogg")
    try Data("isto não é um arquivo de áudio".utf8).write(to: garbage)
    #expect(throws: AudioDecodeError.unreadable) { try Analyzer.analyze(url: garbage) }
    #expect(OggAudio.comments(url: garbage).isEmpty)
    #expect(OggAudio.duration(url: garbage) == 0)

    // Só o começo de um OGG de verdade: abre o cabeçalho, mas não há áudio.
    let cut = folder.appendingPathComponent("cortado.ogg")
    try Data(contentsOf: Fixtures.ogg(in: folder)).prefix(300).write(to: cut)
    #expect(throws: AudioDecodeError.self) { try Analyzer.analyze(url: cut) }
    #expect(try leftovers(of: garbage).isEmpty)
    #expect(try leftovers(of: cut).isEmpty)
}


@Test func oggDamagedInTheMiddleIsNotAnalysedAsIfItWereWhole() throws {
    // O arquivo diz ter 1 segundo, mas um trecho do meio está destruído: o Clave não pode analisar só o
    // começo e mostrar o resultado como se fosse a música inteira.
    let folder = try Fixtures.folder()
    var bytes = [UInt8](try Data(contentsOf: Fixtures.ogg(in: folder)))
    for index in (bytes.count * 2 / 5)..<(bytes.count * 4 / 5) { bytes[index] = 0 }
    let damaged = folder.appendingPathComponent("estragado.ogg")
    try Data(bytes).write(to: damaged)
    #expect(throws: AudioDecodeError.self) { try Analyzer.analyze(url: damaged) }
    #expect(try leftovers(of: damaged).isEmpty)
}
