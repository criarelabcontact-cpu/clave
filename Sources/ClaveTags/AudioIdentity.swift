import AVFoundation
import CryptoKit
import Foundation

/// Duas "impressões digitais" do áudio de um arquivo, para provar que gravar tags não mexeu na música.
public enum AudioIdentity {
    /// Impressão dos bytes de áudio do arquivo: tudo o que não é tag (no MP3, o que vem depois da tag;
    /// no WAV e no AIFF, todos os pedaços menos o de tags; no FLAC, o formato e os quadros; no M4A, tudo
    /// menos o índice, que guarda as tags).
    public static func payloadDigest(url: URL) throws -> Data {
        let format = try TagFormat.detect(url: url)
        let file = try FileBytes(url: url)
        var hasher = SHA256()
        func add(_ offset: Int, _ count: Int) throws {
            var position = offset
            var remaining = count
            while remaining > 0 {
                let block = try file.exactly(at: position, count: min(remaining, 1 << 20))
                hasher.update(data: block)
                position += block.count
                remaining -= block.count
            }
        }
        switch format {
        case .mp3:
            let start = try MP3Tags.leadingTag(file).audioStart
            try add(start, file.size - start)
        case .wav, .aiff:
            let layout = try ChunkTags.layout(file)
            for chunk in layout.chunks where !chunk.isTag { try add(chunk.offset, 8 + chunk.size) }
            try add(layout.trailingStart, file.size - layout.trailingStart)
        case .flac:
            let layout = try FLACTags.layout(file)
            try add(layout.blocks[0].offset + 4, layout.blocks[0].size)
            try add(layout.audioStart, file.size - layout.audioStart)
        case .mp4:
            for atom in try MP4Tags.topLevel(file) where atom.type != "moov" { try add(atom.offset, atom.size) }
        }
        return Data(hasher.finalize())
    }

    /// Impressão das amostras que o sistema decodifica do arquivo, do começo ao fim, e quantas são.
    public static func decodedDigest(url: URL) throws -> (frames: Int64, digest: Data) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let capacity: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              buffer.floatChannelData != nil else { throw SafeWriteError.cannotVerify }
        var hasher = SHA256()
        var frames: Int64 = 0
        while true {
            do {
                try file.read(into: buffer, frameCount: capacity)
            } catch {
                // Alguns arquivos dão erro ao chegar no fim; antes de ler qualquer coisa, é erro de verdade.
                if frames == 0 { throw error }
                break
            }
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            for channel in 0..<Int(format.channelCount) {
                let samples = UnsafeRawBufferPointer(start: buffer.floatChannelData![channel], count: count * MemoryLayout<Float>.size)
                hasher.update(bufferPointer: samples)
            }
            frames += Int64(count)
        }
        return (frames, Data(hasher.finalize()))
    }
}
