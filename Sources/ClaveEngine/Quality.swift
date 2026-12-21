import Accelerate
import Foundation

/// Medidas simples de qualidade do áudio, usadas para apontar faixas "a melhorar".
public struct QualityReport: Codable, Sendable, Equatable {
    /// Parcela das amostras que estão em trechos achatados no limite (distorção).
    public let clippedFraction: Double
    public let peakDb: Double
    public let rmsDb: Double

    public init(clippedFraction: Double, peakDb: Double, rmsDb: Double) {
        self.clippedFraction = clippedFraction
        self.peakDb = peakDb
        self.rmsDb = rmsDb
    }

    /// Distorcida, baixa demais, ou com o pico bem abaixo do limite.
    public var needsImprovement: Bool {
        clippedFraction > Quality.clippedFractionLimit || rmsDb < Quality.quietRmsDb || peakDb < Quality.lowPeakDb
    }
}

public enum Quality {
    static let clippedFractionLimit = 0.0005
    static let quietRmsDb = -22.0
    static let lowPeakDb = -6.0
    /// Uma amostra conta como "cortada" quando 3 ou mais seguidas estão em |x| ≥ 0,999.
    static let clipLevel: Float = 0.999
    static let clipRun = 3
    static let floorDb = -120.0

    public static func assess(samples: [Float]) -> QualityReport {
        var accumulator = QualityAccumulator()
        samples.withUnsafeBufferPointer { accumulator.add($0) }
        return accumulator.report
    }
}

/// Mede qualidade enquanto o áudio chega em blocos.
struct QualityAccumulator {
    private var count = 0
    private var sumOfSquares = 0.0
    private var peak: Float = 0
    private var clipped = 0
    private var run = 0

    mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }
        var blockPeak: Float = 0
        var blockSum: Float = 0
        vDSP_maxmgv(base, 1, &blockPeak, vDSP_Length(samples.count))
        vDSP_svesq(base, 1, &blockSum, vDSP_Length(samples.count))
        peak = max(peak, blockPeak)
        sumOfSquares += Double(blockSum)
        count += samples.count

        // Só percorre amostra a amostra quando o bloco chega perto do limite.
        guard blockPeak >= Quality.clipLevel else {
            closeRun()
            return
        }
        for sample in samples {
            if abs(sample) >= Quality.clipLevel {
                run += 1
            } else {
                closeRun()
            }
        }
    }

    private mutating func closeRun() {
        if run >= Quality.clipRun { clipped += run }
        run = 0
    }

    var report: QualityReport {
        guard count > 0 else {
            return QualityReport(clippedFraction: 0, peakDb: Quality.floorDb, rmsDb: Quality.floorDb)
        }
        let pending = run >= Quality.clipRun ? run : 0
        let rms = (sumOfSquares / Double(count)).squareRoot()
        return QualityReport(
            clippedFraction: Double(clipped + pending) / Double(count),
            peakDb: decibels(Double(peak)),
            rmsDb: decibels(rms)
        )
    }

    private func decibels(_ value: Double) -> Double {
        value > 0 ? max(Quality.floorDb, 20 * log10(value)) : Quality.floorDb
    }
}
