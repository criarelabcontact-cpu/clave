import ClaveLanguage
import AVFoundation
import ClaveEngine
import ClaveLibrary
import ClaveStems
import Foundation

enum MashupExportError: Error, Equatable {
    /// Falta espaço no disco; `needed` é quanto precisa estar livre, em bytes.
    case notEnoughSpace(needed: Int64)
    /// O arquivo de música não está onde deveria (o nome dele).
    case missingFile(String)
    /// Outra falha, já como frase para o dono.
    case failed(String)
}

/// Entrega as faixas de um mashup para o dono levar a outro programa: cópias dos arquivos como estão, ou
/// versões em WAV já no andamento e no tom do mashup. Os originais nunca são alterados, e nenhum arquivo
/// que já exista é trocado.
enum MashupExport {
    /// As versões ajustadas ficam em pastas com este começo de nome, dentro da pasta temporária do sistema.
    static let temporaryPrefix = "clave-mashup-"
    /// Folga exigida além do tamanho dos arquivos, para o disco não ficar no limite.
    static let margin: Int64 = 50 * 1_024 * 1_024

    /// Espaço livre no disco da pasta, em bytes.
    static func freeSpace(at folder: URL) -> Int64? {
        // Em HD externo que não é no formato da Apple a primeira medida do sistema vem zerada: ver `DiskSpace`.
        DiskSpace.free(at: folder)
    }

    // MARK: - Copiar os arquivos como estão

    /// Copia os arquivos para a pasta. Se já existe um arquivo com o mesmo nome, a cópia ganha " (2)", " (3)"…
    /// Confere antes se todos os arquivos existem e se há espaço; se não, não copia nenhum.
    static func copy(_ urls: [URL], to folder: URL, freeSpace: Int64? = nil) throws -> [URL] {
        let manager = FileManager.default
        var total: Int64 = 0
        for url in urls {
            guard manager.fileExists(atPath: url.path) else { throw MashupExportError.missingFile(url.lastPathComponent) }
            total += ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw MashupExportError.failed(L("A pasta escolhida não existe mais."))
        }
        if let free = freeSpace ?? Self.freeSpace(at: folder), free < total + margin {
            throw MashupExportError.notEnoughSpace(needed: total + margin)
        }
        var copied: [URL] = []
        for url in urls {
            // Primeiro com um nome provisório: se a cópia falhar no meio, não fica um arquivo pela metade com cara de pronto.
            let temporary = folder.appendingPathComponent(".clave-copia-\(UUID().uuidString).tmp")
            do {
                try manager.copyItem(at: url, to: temporary)
                copied.append(try place(temporary, as: url.lastPathComponent, in: folder))
            } catch {
                try? manager.removeItem(at: temporary)
                throw (error as? MashupExportError) ?? MashupExportError.failed(L("Não consegui copiar “\(url.lastPathComponent)”."))
            }
        }
        return copied
    }

    /// Dá ao arquivo provisório o primeiro nome livre: "nome.wav", "nome (2).wav"…
    private static func place(_ temporary: URL, as name: String, in folder: URL) throws -> URL {
        let base = (name as NSString).deletingPathExtension
        let ending = (name as NSString).pathExtension.isEmpty ? "" : "." + (name as NSString).pathExtension
        for number in 1...9_999 {
            let destination = folder.appendingPathComponent(number == 1 ? name : "\(base) (\(number))\(ending)")
            if FileManager.default.fileExists(atPath: destination.path) { continue }
            do {
                // Mover não troca um arquivo que exista: se apareceu um no meio-tempo, tenta o próximo nome.
                try FileManager.default.moveItem(at: temporary, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw MashupExportError.failed(L("Não consegui dar um nome para a cópia de “\(name)”."))
    }

    // MARK: - Versão já no andamento e no tom do mashup

    /// O tamanho, em bytes, do WAV (estéreo, 16 bits, 44,1 kHz) de uma faixa de `duration` segundos tocada em `rate`.
    static func renderedSize(duration: Double, rate: Double) -> Int64 {
        Int64((duration / rate * DeckAudio.sampleRate).rounded(.up)) * 4 + 4_096
    }

    /// "Artista - Título (124 BPM 12A).wav".
    static func renderedName(for track: Track, bpm: Double?, key: MusicalKey?) -> String {
        var name = track.artist.isEmpty ? track.title : "\(track.artist) - \(track.title)"
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = track.url.deletingPathExtension().lastPathComponent }
        // O que não pode ir num nome de arquivo vira hífen.
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var details: [String] = []
        if let bpm, bpm.isFinite, bpm > 0 {
            let rounded = (bpm * 10).rounded() / 10
            let text = rounded == rounded.rounded()
                ? String(Int(rounded)) : String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
            details.append(L("\(text) BPM"))
        }
        if let key { details.append(key.code) }
        return name + (details.isEmpty ? "" : " (\(details.joined(separator: " ")))") + ".wav"
    }

    /// Grava em `destination` a faixa tocada em `rate` e transposta em `semitones`, num WAV de 16 bits.
    /// Passa pelo mesmo motor dos decks, sem alto-falante. `destination` não pode existir.
    /// "15 minutos", "90 segundos".
    static func limitText(_ seconds: Double) -> String { DeckAudio.limitText(seconds) }

    @MainActor
    static func render(
        _ source: URL, rate: Double, semitones: Int, to destination: URL, freeSpace: Int64? = nil,
        maxSeconds: Double = DeckAudio.maxSeconds
    ) async throws {
        let manager = FileManager.default
        let name = source.lastPathComponent
        guard manager.fileExists(atPath: source.path) else { throw MashupExportError.missingFile(name) }
        guard !manager.fileExists(atPath: destination.path) else {
            throw MashupExportError.failed(L("Já existe um arquivo chamado “\(destination.lastPathComponent)”."))
        }
        let audio: DeckAudio
        do {
            audio = try await Task.detached(priority: .userInitiated) {
                try DeckAudio.decode(url: source, maxSeconds: maxSeconds)
            }.value
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            throw MashupExportError.missingFile(name)
        } catch {
            throw MashupExportError.failed(L("Não consegui ler “\(name)”."))
        }
        // Faixa mais longa que o limite do deck sairia cortada: melhor dizer do que entregar pela metade.
        guard !audio.wasCut else {
            throw MashupExportError.failed(L("“\(name)” é longa demais para a versão ajustada (o limite é de \(limitText(maxSeconds)))."))
        }
        let speed = rate.isFinite ? max(0.5, min(2, rate)) : 1
        let folder = destination.deletingLastPathComponent()
        let needed = renderedSize(duration: audio.duration, rate: speed) + margin
        if let free = freeSpace ?? Self.freeSpace(at: folder), free < needed {
            throw MashupExportError.notEnoughSpace(needed: needed)
        }

        let engine = DeckEngine(offline: true)
        engine.masterVolume = 1
        engine.install(audio, on: .a)
        engine.setRate(speed, for: .a)
        engine.setSemitones(semitones, for: .a)
        engine.play(.a)
        let total = Int((Double(audio.frames) / speed).rounded(.up))
        // O som sai do motor um pouco depois de lido: esse começo em silêncio não vai para o arquivo.
        var skip = Int(DeckEngine.latencyFrames)
        let temporary = folder.appendingPathComponent(".clave-render-\(UUID().uuidString).wav")
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: DeckAudio.sampleRate, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ]
            var file: AVAudioFile? = try AVAudioFile(forWriting: temporary, settings: settings)
            let chunk = 32_768
            guard let format = file?.processingFormat, format.channelCount == 2,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)),
                  let channels = buffer.floatChannelData else {
                throw MashupExportError.failed(L("Não consegui gravar “\(destination.lastPathComponent)”."))
            }
            var written = 0
            while written < total {
                let rendered = try engine.renderOffline(frames: chunk)
                let offset = min(skip, rendered.left.count)
                skip -= offset
                let count = min(rendered.left.count - offset, total - written)
                if count > 0 {
                    rendered.left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress! + offset, count: count) }
                    rendered.right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress! + offset, count: count) }
                    buffer.frameLength = AVAudioFrameCount(count)
                    try file?.write(from: buffer)
                    written += count
                }
                // Deixa a tela respirar entre um pedaço e outro.
                await Task.yield()
            }
            file = nil          // fecha o arquivo antes de dar o nome definitivo
            try manager.moveItem(at: temporary, to: destination)
        } catch {
            try? manager.removeItem(at: temporary)
            throw (error as? MashupExportError) ?? MashupExportError.failed(L("Não consegui gravar “\(destination.lastPathComponent)”."))
        }
    }

    /// Apaga as pastas de versões ajustadas que sobraram de outra vez (o app fechou com a janela aberta).
    static func removeStaleTemporaries(
        in directory: URL = FileManager.default.temporaryDirectory, olderThan age: TimeInterval = 3_600
    ) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix(temporaryPrefix) {
            let url = directory.appendingPathComponent(name)
            let modified = (try? manager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            if let modified, Date().timeIntervalSince(modified) < age { continue }
            try? manager.removeItem(at: url)
        }
    }

    /// O erro como frase para o dono.
    static func userMessage(_ error: Error) -> String {
        switch error as? MashupExportError {
        case .missingFile(let name): return L("Não encontrei o arquivo “\(name)”.")
        case .notEnoughSpace(let needed):
            return L("Falta espaço no disco: são precisos cerca de \(needed / 1_048_576) MB livres.")
        case .failed(let text): return text
        case nil: return L("Não consegui exportar: \(error.localizedDescription)")
        }
    }
}
