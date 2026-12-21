import ClaveLanguage
import Foundation

public enum SafeWriteError: Error, Equatable {
    case fileMissing
    case folderNotWritable
    case noSpace
    /// O áudio do arquivo original não pôde ser lido, então não há como conferir a cópia.
    case cannotVerify
    /// A cópia saiu com o áudio diferente do original.
    case audioChanged
    /// As tags relidas da cópia não são as que foram pedidas.
    case tagsNotConfirmed
}

/// Grava tags sem risco para a música: escreve numa cópia ao lado do arquivo, confere a cópia e só
/// então troca o original por ela. Se qualquer passo falhar, o original fica como estava.
public enum SafeTagWriter {
    public typealias Writer = (TagChanges, URL, URL) throws -> Void

    /// Folga exigida no disco além do tamanho do arquivo.
    static let spaceMargin: Int64 = 1 << 20

    /// Devolve as tags relidas do arquivo já trocado.
    @discardableResult
    public static func apply(_ changes: TagChanges, to url: URL, writer: Writer = TagFile.write) throws -> TagData {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { throw SafeWriteError.fileMissing }
        let folder = url.deletingLastPathComponent()
        guard files.isWritableFile(atPath: folder.path), files.isWritableFile(atPath: url.path) else {
            throw SafeWriteError.folderNotWritable
        }
        let attributes = try files.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           Int64(free) < size + extraBytes(changes) + spaceMargin {
            throw SafeWriteError.noSpace
        }

        // Primeiro o original: se nem ele dá para ler e tocar, o Clave não mexe.
        let tagsBefore = try TagFile.read(url: url)
        let payload = try AudioIdentity.payloadDigest(url: url)
        let decoded: (frames: Int64, digest: Data)
        do {
            decoded = try AudioIdentity.decodedDigest(url: url)
        } catch {
            throw SafeWriteError.cannotVerify
        }
        guard decoded.frames > 0 else { throw SafeWriteError.cannotVerify }

        // A cópia fica na mesma pasta (mesmo disco), escondida, com a mesma extensão.
        let name = ".\(url.deletingPathExtension().lastPathComponent).clave-\(UUID().uuidString.prefix(8)).\(url.pathExtension)"
        let copy = folder.appendingPathComponent(name)
        defer { try? files.removeItem(at: copy) }
        do {
            try writer(changes, url, copy)
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw SafeWriteError.noSpace
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            throw SafeWriteError.folderNotWritable
        }

        guard (try? AudioIdentity.payloadDigest(url: copy)) == payload else { throw SafeWriteError.audioChanged }
        guard let after = try? AudioIdentity.decodedDigest(url: copy),
              after.frames == decoded.frames, after.digest == decoded.digest else { throw SafeWriteError.audioChanged }
        guard let written = try? TagFile.read(url: copy), confirms(changes, written),
              preserves(changes, before: tagsBefore, after: written) else {
            throw SafeWriteError.tagsNotConfirmed
        }

        var keep: [FileAttributeKey: Any] = [:]
        if let created = attributes[.creationDate] { keep[.creationDate] = created }
        if let permissions = attributes[.posixPermissions] { keep[.posixPermissions] = permissions }
        try? files.setAttributes(keep, ofItemAtPath: copy.path)
        _ = try files.replaceItemAt(url, withItemAt: copy)
        return written
    }

    /// Os campos que não foram pedidos têm de sair da gravação como entraram.
    static func preserves(_ changes: TagChanges, before: TagData, after: TagData) -> Bool {
        for field in TextField.allCases where field.change(in: changes) == nil {
            if field.value(in: before) != field.value(in: after) { return false }
        }
        if changes.artwork == .keep, before.artwork != after.artwork { return false }
        if changes.backupArtwork == .keep, before.backupArtwork != after.backupArtwork { return false }
        if changes.seratoMarkers2 == .keep, before.seratoMarkers2 != after.seratoMarkers2 { return false }
        if before.hasOldSeratoMarkers != after.hasOldSeratoMarkers { return false }
        return true
    }

    private static let leftoverName = try! NSRegularExpression(pattern: #"^\.(.+)\.clave-[0-9A-F]{8}\.([A-Za-z0-9]+)$"#)

    /// Apaga as cópias de conferência que sobraram de uma gravação interrompida (app fechado à força, queda
    /// de luz). Só sai o arquivo que tem o nome que o Clave dá, tem o original ao lado e não é de agora.
    @discardableResult
    public static func removeLeftovers(in folder: URL, olderThan age: TimeInterval = 60) -> Int {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: folder.path) else { return 0 }
        var removed = 0
        for name in names where name.hasPrefix(".") {
            let range = NSRange(name.startIndex..., in: name)
            guard let match = leftoverName.firstMatch(in: name, range: range),
                  let base = Range(match.range(at: 1), in: name), let ext = Range(match.range(at: 2), in: name) else { continue }
            let original = folder.appendingPathComponent("\(name[base]).\(name[ext])")
            let leftover = folder.appendingPathComponent(name)
            guard files.fileExists(atPath: original.path),
                  let modified = (try? files.attributesOfItem(atPath: leftover.path))?[.modificationDate] as? Date,
                  Date().timeIntervalSince(modified) > age else { continue }
            if (try? files.removeItem(at: leftover)) != nil { removed += 1 }
        }
        return removed
    }

    private static func extraBytes(_ changes: TagChanges) -> Int64 {
        var total: Int64 = 64 * 1024
        if case .set(let image) = changes.artwork { total += Int64(image.count) }
        if case .set(let image) = changes.backupArtwork { total += Int64(image.count) }
        return total
    }

    /// Cada campo pedido tem de estar na cópia como foi pedido.
    static func confirms(_ changes: TagChanges, _ written: TagData) -> Bool {
        for field in TextField.allCases {
            guard let wanted = field.change(in: changes)?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            let found = field.value(in: written)
            if wanted == found { continue }
            // O M4A só guarda BPM inteiro.
            if field == .bpm, let a = Double(wanted), let b = Double(found), a.rounded() == b.rounded() { continue }
            return false
        }
        if case .set(let image) = changes.artwork, written.artwork != image { return false }
        if case .set(let image) = changes.backupArtwork, written.backupArtwork != image { return false }
        if changes.backupArtwork == .remove, written.backupArtwork != nil { return false }
        if case .set(let markers) = changes.seratoMarkers2, written.seratoMarkers2 != markers { return false }
        return true
    }
}

/// O erro de gravação dito em português simples, para mostrar ao dono.
public func tagUserMessage(for error: Error) -> String {
    switch error {
    case TagError.unsupportedFormat:
        return L("O Clave não grava tags neste tipo de arquivo.")
    case TagError.mismatchedExtension:
        return L("A extensão do arquivo não bate com o conteúdo dele. Não gravei.")
    case TagError.tooLarge:
        return L("A capa ou as tags ficaram grandes demais para este formato.")
    case TagError.malformed(let detail):
        return L("O arquivo foge do padrão (\(detail)). Não gravei para não arriscar.")
    case SafeWriteError.fileMissing:
        return L("Arquivo não encontrado.")
    case SafeWriteError.folderNotWritable:
        return L("Sem permissão para gravar neste arquivo ou nesta pasta.")
    case SafeWriteError.noSpace:
        return L("Não há espaço livre no disco para gravar com segurança.")
    case SafeWriteError.cannotVerify:
        return L("Não consegui ler o áudio deste arquivo para conferir, então não gravei.")
    case SafeWriteError.audioChanged:
        return L("A cópia de conferência saiu com o áudio diferente. O arquivo original não foi alterado.")
    case SafeWriteError.tagsNotConfirmed:
        return L("As tags não ficaram como pedido na cópia de conferência. O arquivo original não foi alterado.")
    default:
        return L("Não consegui gravar: \(error.localizedDescription).")
    }
}
