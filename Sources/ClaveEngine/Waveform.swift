import AVFoundation
import Accelerate

/// Forma de onda resumida para desenho: o menor e o maior valor de cada fatia da música.
public struct WaveformPeaks: Codable, Sendable, Equatable {
    public let mins: [Float]
    public let maxs: [Float]

    public init(mins: [Float], maxs: [Float]) {
        self.mins = mins
        self.maxs = maxs
    }
}

public enum Waveform {
    public static func peaks(samples: [Float], buckets: Int = 1_200) -> WaveformPeaks {
        var accumulator = PeakAccumulator(totalFrames: Int64(samples.count), buckets: buckets)
        samples.withUnsafeBufferPointer { accumulator.add($0) }
        return accumulator.result
    }

    /// Lê o arquivo inteiro em blocos, sem guardar o áudio na memória.
    public static func peaks(url: URL, buckets: Int = 1_200) throws -> WaveformPeaks {
        let reader = try MonoReader(url: url)
        var accumulator = PeakAccumulator(totalFrames: reader.totalFrames, buckets: buckets)
        while let buffer = reader.nextBuffer(limit: reader.totalFrames) {
            accumulator.add(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
        guard accumulator.framesSeen > 0 else { throw AudioDecodeError.unreadable }
        return accumulator.result
    }
}

/// Acumula mínimo e máximo por fatia enquanto o áudio chega em blocos.
struct PeakAccumulator {
    private let totalFrames: Int64
    private let buckets: Int
    private var mins: [Float]
    private var maxs: [Float]
    private var touched: [Bool]
    private(set) var framesSeen: Int64 = 0

    init(totalFrames: Int64, buckets: Int) {
        self.totalFrames = max(1, totalFrames)
        self.buckets = max(1, buckets)
        mins = [Float](repeating: 0, count: self.buckets)
        maxs = [Float](repeating: 0, count: self.buckets)
        touched = [Bool](repeating: false, count: self.buckets)
    }

    mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress else { return }
        var offset = 0
        while offset < samples.count {
            let bucket = min(buckets - 1, Int(framesSeen * Int64(buckets) / totalFrames))
            // Primeiro quadro que já pertence à fatia seguinte (arredondado para cima).
            let bucketEnd = (Int64(bucket + 1) * totalFrames + Int64(buckets) - 1) / Int64(buckets)
            let remainingInBucket = bucket == buckets - 1 ? Int64.max : max(1, bucketEnd - framesSeen)
            let count = Int(min(Int64(samples.count - offset), remainingInBucket))

            var low: Float = 0
            var high: Float = 0
            vDSP_minv(base + offset, 1, &low, vDSP_Length(count))
            vDSP_maxv(base + offset, 1, &high, vDSP_Length(count))
            if touched[bucket] {
                mins[bucket] = min(mins[bucket], low)
                maxs[bucket] = max(maxs[bucket], high)
            } else {
                mins[bucket] = low
                maxs[bucket] = high
                touched[bucket] = true
            }
            offset += count
            framesSeen += Int64(count)
        }
    }

    var result: WaveformPeaks { WaveformPeaks(mins: mins, maxs: maxs) }
}
