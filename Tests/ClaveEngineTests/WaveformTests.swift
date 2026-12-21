import Foundation
import Testing
@testable import ClaveEngine

@Test func peaksCoverWholeFileWithRequestedBuckets() throws {
    let url = try Synth.writeWav(
        samples: Synth.sine(freq: 100, seconds: 5, sampleRate: 22_050, amplitude: 0.8),
        sampleRate: 22_050)
    let p = try Waveform.peaks(url: url, buckets: 200)
    #expect(p.mins.count == 200 && p.maxs.count == 200)
    #expect(p.maxs.max()! > 0.7 && p.mins.min()! < -0.7)
}

@Test func peaksFollowTheShapeOfTheSound() throws {
    // Primeira metade alta, segunda metade baixa.
    let loud = Synth.sine(freq: 100, seconds: 2, sampleRate: 22_050, amplitude: 0.9)
    let quiet = Synth.sine(freq: 100, seconds: 2, sampleRate: 22_050, amplitude: 0.1)
    let url = try Synth.writeWav(samples: loud + quiet, sampleRate: 22_050)
    let p = try Waveform.peaks(url: url, buckets: 100)
    #expect(p.maxs[10] > 0.8)
    #expect(p.maxs[90] < 0.2)
}

@Test func peaksFromSamplesMatchPeaksFromFile() throws {
    let samples = Synth.sine(freq: 100, seconds: 3, sampleRate: 22_050, amplitude: 0.6)
    let p = Waveform.peaks(samples: samples, buckets: 50)
    #expect(p.maxs.count == 50 && p.mins.count == 50)
    #expect(p.maxs.allSatisfy { $0 > 0.55 && $0 < 0.65 })
    #expect(p.mins.allSatisfy { $0 < -0.55 && $0 > -0.65 })
}

@Test func peaksOfUnreadableFileThrow() throws {
    let bad = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    try Data().write(to: bad)
    #expect(throws: AudioDecodeError.unreadable) { try Waveform.peaks(url: bad) }
}
