import CryptoKit
import Foundation

/// A pasta temporária onde ficam os stems já calculados, para não refazer a conta quando a mesma faixa volta
/// a um deck. Nada aqui é guardado de vez: a pasta tem um limite de tamanho e é apagada quando o app fecha.
public final class StemCache: @unchecked Sendable {
    /// Toda pasta de stems começa assim, dentro da pasta temporária do sistema.
    public static let folderPrefix = "clave-stems-"
    /// O máximo que os stems guardados ocupam: 2 GB.
    public static let defaultLimit: Int64 = 2 * 1_024 * 1_024 * 1_024
    /// Espaço que tem de sobrar no disco depois de guardar um conjunto.
    public static let defaultMargin: Int64 = 500 * 1_024 * 1_024

    private static let magic = Array("CLVSTEM1".utf8)
    private static let headerBytes = 16

    public let folder: URL
    private let limit: Int64
    private let margin: Int64
    private let lock = NSLock()

    /// Cria a pasta `clave-stems-<código>` dentro de `root`.
    public init(
        root: URL = FileManager.default.temporaryDirectory, limit: Int64 = StemCache.defaultLimit,
        margin: Int64 = StemCache.defaultMargin
    ) {
        // O número do processo vai no nome: é por ele que uma abertura futura sabe se o dono da pasta ainda existe.
        folder = root.appendingPathComponent("\(Self.folderPrefix)\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)")
        self.limit = limit
        self.margin = margin
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// A chave de um arquivo de música: muda se o arquivo mudar (tamanho ou data) ou se o deck ler outro tanto dele.
    public static func key(for url: URL, maxSeconds: Double) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = attributes[.modificationDate] as? Date
        else { return nil }
        let text = "\(url.standardizedFileURL.path)|\(size)|\(modified.timeIntervalSince1970)|\(maxSeconds)"
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Onde ficam os stems de uma chave.
    public func fileURL(for key: String) -> URL {
        folder.appendingPathComponent(key + ".stems")
    }

    private static func fileBytes(frames: Int) -> Int64 {
        Int64(headerBytes) + Int64(frames) * 12
    }

    /// Os stems guardados para a chave, ou `nil` se não há, se o tamanho não é o da faixa ou se o arquivo está estragado.
    public func load(key: String, frames: Int) -> StemSet? {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: key)
        let manager = FileManager.default
        guard let size = ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value else { return nil }
        guard let file = fopen(url.path, "rb") else { return nil }
        var header = [UInt8](repeating: 0, count: Self.headerBytes)
        let headerRead = fread(&header, 1, Self.headerBytes, file)
        let stored = header[8..<16].enumerated().reduce(Int64(0)) { $0 | Int64($1.element) << (8 * Int64($1.offset)) }
        guard headerRead == Self.headerBytes, Array(header[0..<8]) == Self.magic, stored >= 0,
              size == Self.fileBytes(frames: Int(clamping: stored))
        else {
            // Arquivo pela metade ou de outro formato: não serve para nada.
            fclose(file)
            try? manager.removeItem(at: url)
            return nil
        }
        guard stored == Int64(frames) else {
            fclose(file)
            return nil
        }
        let stems = StemSet(frames: frames)
        var complete = true
        for kind in StemSet.stored {
            for channel in 0..<2 where fread(stems.plane(kind, channel: channel), 2, frames, file) != frames { complete = false }
        }
        fclose(file)
        guard complete else {
            try? manager.removeItem(at: url)
            return nil
        }
        // Usado agora: passa a ser o mais recente.
        try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return stems
    }

    /// Guarda os stems. Se não couber no limite, os mais antigos saem; se nem assim couber, ou se o disco
    /// estiver no fim, não guarda (a separação continua valendo na memória).
    public func store(_ stems: StemSet, key: String) {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        let needed = Self.fileBytes(frames: stems.frames)
        guard needed <= limit else { return }
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = fileURL(for: key)
        try? manager.removeItem(at: url)

        var files = entries()
        var used = files.reduce(Int64(0)) { $0 + $1.size }
        files.sort { $0.modified < $1.modified }
        while used + needed > limit, let oldest = files.first {
            try? manager.removeItem(at: oldest.url)
            used -= oldest.size
            files.removeFirst()
        }
        if let free = DiskSpace.free(at: folder), free - needed < margin { return }

        // Com nome provisório primeiro: um arquivo pela metade nunca fica com cara de pronto.
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard let file = fopen(temporary.path, "wb") else { return }
        var header = Self.magic
        for shift in 0..<8 { header.append(UInt8(truncatingIfNeeded: Int64(stems.frames) >> (8 * Int64(shift)))) }
        var complete = fwrite(header, 1, Self.headerBytes, file) == Self.headerBytes
        for kind in StemSet.stored {
            for channel in 0..<2 where fwrite(stems.plane(kind, channel: channel), 2, stems.frames, file) != stems.frames {
                complete = false
            }
        }
        if fclose(file) != 0 { complete = false }
        guard complete, (try? manager.moveItem(at: temporary, to: url)) != nil else {
            try? manager.removeItem(at: temporary)
            return
        }
    }

    private func entries() -> [(url: URL, size: Int64, modified: Date)] {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.filter { $0.hasSuffix(".stems") }.compactMap { name in
            let url = folder.appendingPathComponent(name)
            guard let attributes = try? manager.attributesOfItem(atPath: url.path),
                  let size = (attributes[.size] as? NSNumber)?.int64Value
            else { return nil }
            return (url, size, attributes[.modificationDate] as? Date ?? .distantPast)
        }
    }

    /// Quanto os stems guardados ocupam agora.
    public var usedBytes: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return entries().reduce(0) { $0 + $1.size }
    }

    /// Apaga a pasta inteira (o app está fechando).
    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Apaga as pastas de stems que sobraram de outra vez (o app fechou à força): na hora, se o processo que
    /// criou a pasta não existe mais; senão, quando a pasta passa de `age` sem uso.
    public static func removeStale(in root: URL = FileManager.default.temporaryDirectory, olderThan age: TimeInterval = 3_600) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasPrefix(folderPrefix) {
            let url = root.appendingPathComponent(name)
            if let owner = ownerProcess(of: name) {
                // O dono está vivo (é este app, ou outro Clave aberto): a pasta está em uso.
                if kill(owner, 0) == 0 || errno == EPERM { continue }
            } else {
                let modified = (try? manager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                if let modified, Date().timeIntervalSince(modified) < age { continue }
            }
            try? manager.removeItem(at: url)
        }
    }

    /// O número do processo que criou a pasta, tirado do nome ("clave-stems-<processo>-<código>").
    private static func ownerProcess(of name: String) -> pid_t? {
        let rest = name.dropFirst(folderPrefix.count)
        guard let dash = rest.firstIndex(of: "-"), let number = pid_t(rest[..<dash]), number > 0 else { return nil }
        return number
    }
}
