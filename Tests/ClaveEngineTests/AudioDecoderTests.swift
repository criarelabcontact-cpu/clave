import Foundation
import Testing
@testable import ClaveEngine

@Test func decodesStereoWavToMonoAtAnalysisRate() throws {
    let url = try Synth.writeWav(
        samples: Synth.sine(freq: 440, seconds: 2, sampleRate: 44_100, amplitude: 0.5),
        sampleRate: 44_100, stereo: true)
    let a = try AudioDecoder.decodeMono(url: url)
    #expect(a.sampleRate == 22_050)
    #expect(abs(Double(a.samples.count) / 22_050 - 2.0) < 0.05)
    #expect(abs(a.fileDuration - 2.0) < 0.05)
    // Os dois canais são iguais, então a mistura mantém a amplitude.
    let peak = a.samples.map(abs).max() ?? 0
    #expect(abs(peak - 0.5) < 0.05)
}

@Test func capsLongFiles() throws {
    let url = try Synth.writeWav(
        samples: Synth.sine(freq: 220, seconds: 30, sampleRate: 22_050, amplitude: 0.3),
        sampleRate: 22_050)
    let a = try AudioDecoder.decodeMono(url: url, maxSeconds: 10)
    #expect(abs(Double(a.samples.count) / 22_050 - 10) < 0.1)
    #expect(abs(a.fileDuration - 30) < 0.1)
}

@Test func rejectsFilesThatAreNotAudio() throws {
    let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    try Data().write(to: empty)
    #expect(throws: AudioDecodeError.unreadable) { try AudioDecoder.decodeMono(url: empty) }

    let text = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    try Data("isto não é áudio".utf8).write(to: text)
    #expect(throws: AudioDecodeError.unreadable) { try AudioDecoder.decodeMono(url: text) }
}

@Test func rejectsMissingFile() {
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    #expect(throws: AudioDecodeError.unreadable) { try AudioDecoder.decodeMono(url: missing) }
}
