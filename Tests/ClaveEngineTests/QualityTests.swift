import Foundation
import Testing
@testable import ClaveEngine

@Test func flagsClippedAndQuietAudio() {
    let clipped = Synth.sine(freq: 100, seconds: 1, sampleRate: 22_050, amplitude: 4).map { max(-1, min(1, $0)) }
    #expect(Quality.assess(samples: clipped).needsImprovement)
    #expect(Quality.assess(samples: Synth.sine(freq: 100, seconds: 1, sampleRate: 22_050, amplitude: 0.02)).needsImprovement)
    #expect(!Quality.assess(samples: Synth.sine(freq: 100, seconds: 1, sampleRate: 22_050, amplitude: 0.7)).needsImprovement)
}

@Test func measuresPeakAndClipping() {
    let clean = Quality.assess(samples: Synth.sine(freq: 100, seconds: 1, sampleRate: 22_050, amplitude: 0.5))
    #expect(abs(clean.peakDb - (-6.02)) < 0.2)
    #expect(abs(clean.rmsDb - (-9.03)) < 0.2)
    #expect(clean.clippedFraction == 0)

    let clipped = Quality.assess(samples: Synth.sine(freq: 100, seconds: 1, sampleRate: 22_050, amplitude: 4).map { max(-1, min(1, $0)) })
    #expect(clipped.clippedFraction > 0.5)
}

@Test func silenceIsMeasuredWithoutCrashing() {
    let q = Quality.assess(samples: Synth.silence(seconds: 1, sampleRate: 22_050))
    #expect(q.peakDb <= -100 && q.rmsDb <= -100)
    #expect(Quality.assess(samples: []).clippedFraction == 0)
}
