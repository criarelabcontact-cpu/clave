import Foundation
import Testing
@testable import ClaveApp

struct SplashTests {
    @Test func theBeadsFollowTheClave() {
        // A clave de son 3-2 em 16 tempos: batidas nos tempos 1, 4, 7, 11 e 13 (contando do zero: 0, 3, 6, 10, 12).
        #expect(SplashTimeline.steps == [0, 3, 6, 10, 12])
        // No símbolo, a primeira batida fica na ponta de baixo do C e as outras seguem no sentido do relógio.
        #expect((0..<5).map(SplashTimeline.beadAngle) == [135, 202.5, 270, 0, 45])
        // As contas aparecem no ritmo: os intervalos entre elas guardam a proporção 3, 3, 4, 2.
        let times = (0..<5).map(SplashTimeline.beadTime)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        #expect(gaps.allSatisfy { $0 > 0 })
        for (gap, steps) in zip(gaps, [3.0, 3, 4, 2]) {
            #expect(abs(gap / gaps[0] * 3 - steps) < 1e-9)
        }
    }

    @Test func theArcArrivesWithEachBead() {
        // O arco vai sendo desenhado a partir da primeira conta e chega em cada conta na hora em que ela aparece.
        for index in 0..<5 {
            let expected = Double(SplashTimeline.steps[index]) / 12
            #expect(abs(SplashTimeline.arcProgress(at: SplashTimeline.beadTime(index)) - expected) < 1e-9)
        }
        #expect(SplashTimeline.arcProgress(at: 0) == 0)
        #expect(SplashTimeline.arcProgress(at: 100) == 1)
    }

    @Test func itLastsAFewSeconds() {
        // "Uns segundos": nem um piscar, nem uma espera.
        #expect(SplashTimeline.total >= 2.5 && SplashTimeline.total <= 3.5)
        // O nome aparece depois da última conta e fica à vista antes de o app entrar.
        #expect(SplashTimeline.wordmarkTime > SplashTimeline.beadTime(4))
        #expect(SplashTimeline.total - SplashTimeline.wordmarkTime >= 0.8)
        // Com "reduzir movimento" ligado no Mac, o logo aparece parado e por menos tempo.
        #expect(SplashTimeline.reducedTotal >= 1 && SplashTimeline.reducedTotal < SplashTimeline.total)
    }

    @Test func theWordmarkKeepsTheBrandProportions() {
        // As medidas do nome "clave" da marca (marca/ferramentas/marca.py): 324,2 de largura por 97 de altura.
        #expect(abs(ClaveWordmark.size.width - 324.213) < 0.01)
        #expect(abs(ClaveWordmark.size.height - 97) < 0.01)
    }
}
