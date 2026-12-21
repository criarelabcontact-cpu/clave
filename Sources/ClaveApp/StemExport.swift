import ClaveLanguage
import ClaveLibrary
import ClaveStems
import Foundation

/// Um pedido de exportação: de qual deck e quais partes.
struct StemExportRequest: Identifiable, Equatable {
    let id = UUID()
    let deck: DeckID
    let kinds: [StemKind]

    static func == (lhs: StemExportRequest, rhs: StemExportRequest) -> Bool { lhs.id == rhs.id }
}

/// Entrega uma parte da faixa (voz, melodia, baixo ou bateria) como arquivo, para levar a outro programa.
/// O formato é WAV estéreo de 16 bits a 44,1 kHz, no andamento e no tom originais da faixa.
enum StemExport {
    static var notReadyText: String { L("Os stems deste deck ainda não estão prontos.") }

    /// "Artista - Título (voz).wav".
    static func fileName(for track: Track, kind: StemKind) -> String {
        var name = track.artist.isEmpty ? track.title : "\(track.artist) - \(track.title)"
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = track.url.deletingPathExtension().lastPathComponent }
        // O que não pode ir num nome de arquivo vira hífen.
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return L("\(name) (\(kind.fileTag)).wav")
    }

    /// Grava as partes pedidas numa pasta própria desta faixa, dentro de `folder`. Demora: chame fora da
    /// linha principal. A parte que já foi gravada antes (a janela de exportar foi aberta de novo) é
    /// reaproveitada. Confere o espaço para o que falta gravar; se faltar, não grava nada.
    static func render(
        _ kinds: [StemKind], track: Track, audio: DeckAudio, stems: StemSet, in folder: URL, freeSpace: Int64? = nil
    ) throws -> [URL] {
        guard stems.frames == audio.frames, stems.frames > 0 else { throw MashupExportError.failed(notReadyText) }
        let manager = FileManager.default
        // A pasta leva a marca do arquivo de música (muda se ele mudar): duas faixas com o mesmo nome não se misturam.
        let mark = StemCache.key(for: track.url, maxSeconds: Double(stems.frames))
            ?? String(UInt(bitPattern: track.path.hashValue), radix: 16)
        let target = folder.appendingPathComponent("exportar-\(mark)")
        let size = StemWav.byteCount(frames: stems.frames)
        let urls = kinds.map { target.appendingPathComponent(fileName(for: track, kind: $0)) }
        func isDone(_ url: URL) -> Bool {
            ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value == size
        }
        let missing = zip(kinds, urls).filter { !isDone($0.1) }
        guard !missing.isEmpty else { return urls }
        let needed = size * Int64(missing.count) + MashupExport.margin
        if let free = freeSpace ?? MashupExport.freeSpace(at: folder), free < needed {
            throw MashupExportError.notEnoughSpace(needed: needed)
        }
        do {
            try manager.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            throw MashupExportError.failed(L("Não consegui criar a pasta temporária para as partes."))
        }
        for (kind, url) in missing {
            // Sobra de uma gravação que não terminou (tamanho errado): sai antes de gravar de novo.
            try? manager.removeItem(at: url)
            do {
                try StemWav.write(kind, stems: stems, left: audio.left, right: audio.right, to: url)
            } catch {
                try? manager.removeItem(at: url)
                throw MashupExportError.failed(L("Não consegui gravar “\(url.lastPathComponent)”."))
            }
        }
        return urls
    }
}
