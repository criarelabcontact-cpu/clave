import Foundation

/// Quanto espaço livre há num disco, do jeito que serve para decidir se um arquivo cabe.
public enum DiskSpace {
    /// O sistema dá duas medidas. A "para coisas importantes" conta também o que ele pode liberar sozinho, mas
    /// só existe em discos no formato da Apple (APFS): nos outros (exFAT, HFS+, FAT, o caso de muito HD
    /// externo) ela vem como zero, e não como "não sei". Zero aí não quer dizer disco cheio: vale a outra.
    public static func usable(important: Int64?, plain: Int?) -> Int64? {
        if let important, important > 0 { return important }
        return plain.map(Int64.init)
    }

    /// Espaço livre no disco da pasta, em bytes; `nil` se o sistema não souber dizer.
    public static func free(at folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return usable(important: values?.volumeAvailableCapacityForImportantUsage, plain: values?.volumeAvailableCapacity)
    }
}
