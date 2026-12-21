import ClaveLanguage
import AVFoundation
import ClaveEngine
import Foundation

/// O áudio de uma faixa pronto para tocar num deck: estéreo, 44,1 kHz, inteiro na memória.
///
/// Fica na memória para a linha de áudio poder ir a qualquer ponto, e repetir um trecho, sem esperar o disco.
final class DeckAudio: @unchecked Sendable {
    static let sampleRate = 44_100.0
    /// O deck lê no máximo os primeiros 15 minutos, para a memória não crescer com gravações longas.
    static let maxSeconds = 900.0

    let frames: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    /// A duração do arquivo inteiro; maior que `duration` quando a faixa foi cortada em `maxSeconds`.
    let fileDuration: Double
    /// `true` quando a faixa é mais longa que o limite e só o começo dela está aqui.
    let wasCut: Bool

    var duration: Double { Double(frames) / Self.sampleRate }

    init(left: [Float], right: [Float], fileDuration: Double? = nil) {
        let count = min(left.count, right.count)
        let leftCopy = UnsafeMutablePointer<Float>.allocate(capacity: max(1, count))
        let rightCopy = UnsafeMutablePointer<Float>.allocate(capacity: max(1, count))
        if count > 0 {
            left.withUnsafeBufferPointer { leftCopy.update(from: $0.baseAddress!, count: count) }
            right.withUnsafeBufferPointer { rightCopy.update(from: $0.baseAddress!, count: count) }
        }
        frames = count
        self.left = leftCopy
        self.right = rightCopy
        self.fileDuration = fileDuration ?? Double(count) / Self.sampleRate
        wasCut = self.fileDuration > Double(count) / Self.sampleRate + 0.5
    }

    private init(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int, fileDuration: Double, wasCut: Bool
    ) {
        self.left = left
        self.right = right
        self.frames = frames
        self.fileDuration = fileDuration
        self.wasCut = wasCut
    }

    /// "15 minutos", "90 segundos".
    static func limitText(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        if whole >= 120, whole % 60 == 0 { return L("\(whole / 60) minutos") }
        return whole == 1 ? L("1 segundo") : L("\(whole) segundos")
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    /// Lê o arquivo inteiro (até `maxSeconds`). Demora: chame fora da linha principal.
    /// Lança `CocoaError(.fileNoSuchFile)` se o arquivo sumiu e `AudioDecodeError` se não for áudio legível.
    /// Chamada de dentro de uma tarefa, para no meio se a tarefa for cancelada (`CancellationError`).
    static func decode(url: URL, maxSeconds: Double = DeckAudio.maxSeconds) throws -> DeckAudio {
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        // OGG passa por um WAV temporário, apagado assim que o áudio está na memória.
        let temporary = OggAudio.isOgg(url) ? try OggAudio.temporaryWav(for: url) : nil
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: temporary ?? url)
        } catch {
            throw AudioDecodeError.unreadable
        }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0, format.channelCount > 0 else { throw AudioDecodeError.unreadable }
        guard file.length > 0 else { throw AudioDecodeError.empty }
        let limit = min(file.length, Int64((max(0, maxSeconds) * rate).rounded()))
        guard limit > 0 else { throw AudioDecodeError.empty }

        let chunk: AVAudioFrameCount = 65_536
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let target = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
              let stereo = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: chunk)
        else { throw AudioDecodeError.unreadable }

        let capacity = Int((Double(limit) * sampleRate / rate).rounded(.up)) + 8_192
        let left = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        var written = 0
        var handedOver = false
        defer {
            if !handedOver {
                left.deallocate()
                right.deallocate()
            }
        }

        var read: Int64 = 0
        /// O próximo pedaço do arquivo, já em dois canais: mono vai para os dois lados; de mais canais, os dois primeiros.
        func nextStereo() -> AVAudioPCMBuffer? {
            // Quem pediu já desistiu desta faixa (trocou de ideia): não vale ler o resto.
            guard read < limit, !Task.isCancelled else { return nil }
            input.frameLength = 0
            guard (try? file.read(into: input, frameCount: AVAudioFrameCount(min(Int64(chunk), limit - read)))) != nil else {
                return nil
            }
            let count = Int(input.frameLength)
            guard count > 0, let channels = input.floatChannelData, let out = stereo.floatChannelData else { return nil }
            out[0].update(from: channels[0], count: count)
            out[1].update(from: channels[format.channelCount > 1 ? 1 : 0], count: count)
            stereo.frameLength = input.frameLength
            read += Int64(count)
            return stereo
        }
        func append(_ buffer: AVAudioPCMBuffer) {
            let count = min(Int(buffer.frameLength), capacity - written)
            guard count > 0, let channels = buffer.floatChannelData else { return }
            (left + written).update(from: channels[0], count: count)
            (right + written).update(from: channels[1], count: count)
            written += count
        }

        if rate == sampleRate {
            while let buffer = nextStereo() { append(buffer) }
        } else {
            guard let converter = AVAudioConverter(from: source, to: target),
                  let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 32_768)
            else { throw AudioDecodeError.unreadable }
            converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            var finished = false
            while !finished {
                output.frameLength = 0
                var conversionError: NSError?
                let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
                    if let buffer = nextStereo() {
                        inputStatus.pointee = .haveData
                        return buffer
                    }
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                append(output)
                if status == .endOfStream || status == .error || output.frameLength == 0 { finished = true }
            }
        }
        try Task.checkCancellation()
        // O arquivo abriu, mas nenhum quadro pôde ser lido.
        guard written > 0 else { throw AudioDecodeError.unreadable }

        // Valores impossíveis (arquivo estragado) viram silêncio, para não contaminar o que vem depois.
        for index in 0..<written {
            if !left[index].isFinite { left[index] = 0 }
            if !right[index].isFinite { right[index] = 0 }
        }
        handedOver = true
        return DeckAudio(
            left: left, right: right, frames: written, fileDuration: Double(file.length) / rate, wasCut: limit < file.length)
    }
}
