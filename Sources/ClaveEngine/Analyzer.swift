import ClaveLanguage
import AVFoundation
import Foundation

/// Tudo o que o app sabe sobre uma faixa depois de analisá-la.
public struct TrackAnalysis: Codable, Sendable, Equatable {
    /// Duração do arquivo inteiro, em segundos.
    public let fileDuration: Double
    /// Quanto do começo foi lido para a análise (no máximo 20 minutos).
    public let analyzedSeconds: Double
    public let tempo: TempoResult?
    public let key: KeyResult?
    public let energy: Int?
    public let cues: [CuePoint]
    /// Energia de cada trecho: do cue `i` até o cue seguinte, e do último cue até o fim da parte analisada.
    public let segmentEnergies: [Int]
    public let quality: QualityReport
    public let waveform: WaveformPeaks
    /// As trocas de acorde da música. `nil` em análises feitas antes de o app saber achar acordes.
    public let chords: [ChordEvent]?

    public init(
        fileDuration: Double, analyzedSeconds: Double, tempo: TempoResult?, key: KeyResult?, energy: Int?,
        cues: [CuePoint], segmentEnergies: [Int], quality: QualityReport, waveform: WaveformPeaks,
        chords: [ChordEvent]? = nil
    ) {
        self.fileDuration = fileDuration
        self.analyzedSeconds = analyzedSeconds
        self.tempo = tempo
        self.key = key
        self.energy = energy
        self.cues = cues
        self.segmentEnergies = segmentEnergies
        self.quality = quality
        self.waveform = waveform
        self.chords = chords
    }
}

public enum Analyzer {
    public static let waveformBuckets = 1_200

    /// Analisa um arquivo de áudio. Lança `AudioDecodeError` se o arquivo não puder ser lido.
    ///
    /// `manualCues` são os cues que o dono já tinha feito à mão nesta faixa: eles ficam como estão,
    /// e os automáticos só ocupam as vagas que sobrarem.
    public static func analyze(
        url: URL, maxSeconds: Double = AudioDecoder.maxAnalysisSeconds, keeping manualCues: [CuePoint] = []
    ) throws -> TrackAnalysis {
        let audio = try AudioDecoder.decodeMono(url: url, maxSeconds: maxSeconds)
        let scan = try scanWholeFile(url: url)
        let samples = audio.samples
        let sampleRate = audio.sampleRate
        let analyzedSeconds = Double(samples.count) / sampleRate

        let tempo = TempoDetector.detect(samples: samples, sampleRate: sampleRate)
        let key = KeyDetector.detect(samples: samples, sampleRate: sampleRate)
        let energy = EnergyMeter.level(samples: samples, sampleRate: sampleRate, bpm: tempo?.bpm)
        let cues = mergeCues(
            manual: manualCues,
            automatic: CueDetector.detect(samples: samples, sampleRate: sampleRate, tempo: tempo))
        let segmentEnergies = segmentEnergies(
            samples: samples, sampleRate: sampleRate, bpm: tempo?.bpm, cues: cues, analyzedSeconds: analyzedSeconds)
        let chords = ChordDetector.detect(samples: samples, sampleRate: sampleRate, tempo: tempo)

        return TrackAnalysis(
            fileDuration: audio.fileDuration, analyzedSeconds: analyzedSeconds,
            tempo: tempo, key: key, energy: energy,
            cues: cues, segmentEnergies: segmentEnergies,
            quality: scan.quality, waveform: scan.waveform, chords: chords)
    }

    /// Energia de cada trecho entre cues. Usada na análise e sempre que o dono mexe nos cues.
    public static func segmentEnergies(
        samples: [Float], sampleRate: Double, bpm: Double?, cues: [CuePoint], analyzedSeconds: Double
    ) -> [Int] {
        guard !cues.isEmpty else { return [] }
        let times = cues.map(\.time).sorted()
        // Só dá para medir até onde a análise leu. Trecho que começa depois disso fica com 0: "sem medida".
        let measured = times.filter { $0 < analyzedSeconds } + [analyzedSeconds]
        let levels = measured.count >= 2
            ? EnergyMeter.levels(samples: samples, sampleRate: sampleRate, bpm: bpm, boundaries: measured)
            : []
        return times.indices.map { $0 < levels.count ? levels[$0] : 0 }
    }

    /// Junta os cues feitos à mão com os automáticos. Os do dono têm prioridade e nunca mudam de lugar;
    /// um automático só entra se houver vaga e se não ficar colado num cue do dono.
    static func mergeCues(manual: [CuePoint], automatic: [CuePoint]) -> [CuePoint] {
        let kept = manual.filter { !$0.isAutomatic }.sorted { $0.time < $1.time }.prefix(CueDetector.maxCues)
        guard !kept.isEmpty else { return automatic }
        var merged = Array(kept)
        for cue in automatic where merged.count < CueDetector.maxCues {
            if merged.allSatisfy({ abs($0.time - cue.time) >= CueDetector.minSpacingSeconds }) {
                merged.append(cue)
            }
        }
        return merged.sorted { $0.time < $1.time }.enumerated().map { index, cue in
            CuePoint(id: cue.id, time: cue.time, name: "Cue \(index + 1)", isAutomatic: cue.isAutomatic)
        }
    }

    /// Uma passada pelo arquivo inteiro na taxa original: forma de onda e qualidade.
    /// A qualidade precisa da taxa original, porque reamostrar suaviza os trechos achatados e esconde a distorção.
    static func scanWholeFile(url: URL) throws -> (waveform: WaveformPeaks, quality: QualityReport) {
        let reader = try MonoReader(url: url)
        var peaks = PeakAccumulator(totalFrames: reader.totalFrames, buckets: waveformBuckets)
        var quality = QualityAccumulator()
        while let buffer = reader.nextBuffer(limit: reader.totalFrames) {
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
            peaks.add(samples)
            quality.add(samples)
        }
        guard peaks.framesSeen > 0 else { throw AudioDecodeError.unreadable }
        guard reader.invalidFraction <= MonoReader.maxInvalidFraction else { throw AudioDecodeError.corrupt }
        return (peaks.result, quality.report)
    }
}

/// Transforma um erro em uma frase que o dono do app entende.
public func userMessage(for error: Error) -> String {
    if let decodeError = error as? AudioDecodeError {
        switch decodeError {
        case .unreadable: return L("Não consegui ler este arquivo de áudio.")
        case .empty: return L("O arquivo está vazio.")
        case .corrupt: return L("O áudio deste arquivo está corrompido.")
        }
    }
    if let cocoaError = error as? CocoaError,
       cocoaError.code == .fileNoSuchFile || cocoaError.code == .fileReadNoSuchFile {
        return L("Arquivo não encontrado.")
    }
    return L("Erro ao analisar: \(error.localizedDescription)")
}
