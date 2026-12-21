import AVFoundation
import Accelerate

/// Áudio já decodificado para análise: um canal, taxa fixa.
public struct DecodedAudio: Sendable {
    public let samples: [Float]
    public let sampleRate: Double
    /// Duração do arquivo inteiro, mesmo quando só o começo foi lido.
    public let fileDuration: Double
}

public enum AudioDecodeError: Error, Equatable {
    /// O arquivo não existe, não é áudio ou está corrompido.
    case unreadable
    /// O arquivo é um áudio válido, mas não tem nenhum som dentro.
    case empty
    /// O arquivo abre, mas boa parte das amostras tem valores impossíveis (disco com defeito, recuperação malfeita).
    case corrupt
}

public enum AudioDecoder {
    public static let analysisSampleRate = 22_050.0
    /// A análise lê no máximo os primeiros 20 minutos, para a memória não crescer com mixes longos.
    public static let maxAnalysisSeconds = 1_200.0

    public static func decodeMono(
        url: URL,
        sampleRate: Double = analysisSampleRate,
        maxSeconds: Double = maxAnalysisSeconds
    ) throws -> DecodedAudio {
        let reader = try MonoReader(url: url)
        let limit = min(reader.totalFrames, Int64((maxSeconds * reader.sampleRate).rounded()))
        var output: [Float] = []
        output.reserveCapacity(Int(Double(limit) / reader.sampleRate * sampleRate) + 4_096)

        if reader.sampleRate == sampleRate {
            while let buffer = reader.nextBuffer(limit: limit) {
                output.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            }
        } else {
            guard let inFormat = AVAudioFormat(standardFormatWithSampleRate: reader.sampleRate, channels: 1),
                  let outFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                  let converter = AVAudioConverter(from: inFormat, to: outFormat),
                  let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 32_768)
            else { throw AudioDecodeError.unreadable }

            var finished = false
            while !finished {
                outBuffer.frameLength = 0
                var conversionError: NSError?
                let status = converter.convert(to: outBuffer, error: &conversionError) { _, inputStatus in
                    if let buffer = reader.nextBuffer(limit: limit) {
                        inputStatus.pointee = .haveData
                        return buffer
                    }
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                if outBuffer.frameLength > 0 {
                    output.append(contentsOf: UnsafeBufferPointer(start: outBuffer.floatChannelData![0], count: Int(outBuffer.frameLength)))
                }
                switch status {
                case .haveData, .inputRanDry: continue
                case .endOfStream: finished = true
                case .error: throw AudioDecodeError.unreadable
                @unknown default: finished = true
                }
            }
        }

        guard !output.isEmpty else { throw AudioDecodeError.unreadable }
        guard reader.invalidFraction <= MonoReader.maxInvalidFraction else { throw AudioDecodeError.corrupt }
        return DecodedAudio(samples: output, sampleRate: sampleRate, fileDuration: reader.duration)
    }
}

/// Lê um arquivo de áudio em blocos, na taxa original, já misturado para um canal.
final class MonoReader {
    let sampleRate: Double
    let totalFrames: Int64
    var duration: Double { Double(totalFrames) / sampleRate }
    private(set) var framesRead: Int64 = 0
    /// Amostras impossíveis encontradas até agora (e trocadas por silêncio).
    private(set) var invalidSamples: Int64 = 0
    var invalidFraction: Double { framesRead > 0 ? Double(invalidSamples) / Double(framesRead) : 0 }

    /// Acima disto (em módulo) a amostra não é áudio: o normal vai de −1 a 1.
    static let invalidMagnitude: Float = 16
    /// Com mais que esta parcela de amostras impossíveis, o arquivo é tratado como corrompido.
    static let maxInvalidFraction = 0.01

    private let file: AVAudioFile
    /// O WAV temporário feito a partir de um OGG; apagado quando o leitor é solto.
    private let temporary: URL?
    private let readBuffer: AVAudioPCMBuffer
    private let monoFormat: AVAudioFormat
    private static let chunk: AVAudioFrameCount = 65_536

    init(url: URL) throws {
        // O sistema não lê OGG: o áudio é decodificado antes para um WAV temporário.
        let temporary = OggAudio.isOgg(url) ? try OggAudio.temporaryWav(for: url) : nil
        do {
            guard let file = try? AVAudioFile(forReading: temporary ?? url) else { throw AudioDecodeError.unreadable }
            let format = file.processingFormat
            guard format.sampleRate > 0, format.channelCount > 0,
                  let readBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.chunk),
                  let monoFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)
            else { throw AudioDecodeError.unreadable }
            guard file.length > 0 else { throw AudioDecodeError.empty }
            self.file = file
            self.temporary = temporary
            self.readBuffer = readBuffer
            self.monoFormat = monoFormat
            self.sampleRate = format.sampleRate
            self.totalFrames = file.length
        } catch {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
            throw error
        }
    }

    deinit {
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
    }

    /// Próximo bloco, ou `nil` no fim, ao atingir `limit` quadros, ou se a leitura falhar no meio.
    func nextBuffer(limit: Int64) -> AVAudioPCMBuffer? {
        guard framesRead < limit else { return nil }
        let want = AVAudioFrameCount(min(Int64(Self.chunk), limit - framesRead))
        readBuffer.frameLength = 0
        guard (try? file.read(into: readBuffer, frameCount: want)) != nil else { return nil }
        let count = Int(readBuffer.frameLength)
        guard count > 0,
              let source = readBuffer.floatChannelData,
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: readBuffer.frameLength)
        else { return nil }
        framesRead += Int64(count)
        mono.frameLength = readBuffer.frameLength

        let destination = mono.floatChannelData![0]
        let channels = Int(readBuffer.format.channelCount)
        destination.update(from: source[0], count: count)
        if channels > 1 {
            for channel in 1..<channels {
                vDSP_vadd(destination, 1, source[channel], 1, destination, 1, vDSP_Length(count))
            }
            var scale = 1 / Float(channels)
            vDSP_vsmul(destination, 1, &scale, destination, 1, vDSP_Length(count))
        }
        invalidSamples += Int64(Self.silenceInvalidSamples(destination, count: count))
        return mono
    }

    /// Troca por silêncio as amostras impossíveis (não finitas ou absurdamente altas) e devolve quantas eram.
    /// Sem isso, um único valor inválido contamina todas as contas e o resultado nem pode ser gravado.
    static func silenceInvalidSamples(_ samples: UnsafeMutablePointer<Float>, count: Int) -> Int {
        var sum: Float = 0
        var peak: Float = 0
        vDSP_sve(samples, 1, &sum, vDSP_Length(count))
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count))
        // Caminho rápido: soma finita e pico normal garantem que não há nada inválido no bloco.
        if sum.isFinite, peak <= invalidMagnitude { return 0 }
        var invalid = 0
        for index in 0..<count where !(samples[index].magnitude <= invalidMagnitude) {
            samples[index] = 0
            invalid += 1
        }
        return invalid
    }
}
