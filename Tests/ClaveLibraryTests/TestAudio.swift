import AVFoundation
import Foundation

/// Arquivos de apoio para os testes da coleção.
enum TestAudio {
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clave-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Grava um WAV curto (um tom de 440 Hz) e devolve o caminho.
    @discardableResult
    static func writeWav(named name: String, in folder: URL, seconds: Double = 1) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sampleRate = 22_050.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let count = Int(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        let step = 2 * Double.pi * 440 / sampleRate
        for i in 0..<count { buffer.floatChannelData![0][i] = Float(0.5 * sin(step * Double(i))) }
        try file.write(from: buffer)
        return url
    }

    /// Cria um arquivo qualquer (vazio), só para existir no disco.
    @discardableResult
    static func touch(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        return url
    }
}
