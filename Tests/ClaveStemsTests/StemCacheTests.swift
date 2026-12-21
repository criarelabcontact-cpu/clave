import ClaveStems
import Foundation
import Testing

struct StemCacheTests {
    /// Um conjunto de stems pequeno, com valores que dependem de `seed`.
    static func stems(frames: Int, seed: Int) -> StemSet {
        let set = StemSet(frames: frames)
        for (slot, kind) in StemSet.stored.enumerated() {
            for channel in 0..<2 {
                let plane = set.plane(kind, channel: channel)
                for index in 0..<frames { plane[index] = Int16(truncatingIfNeeded: seed &* 31 &+ slot &* 7_919 &+ channel &* 104_729 &+ index &* 13) }
            }
        }
        return set
    }

    static func same(_ a: StemSet, _ b: StemSet) -> Bool {
        guard a.frames == b.frames else { return false }
        for kind in StemSet.stored {
            for channel in 0..<2 where memcmp(a.plane(kind, channel: channel), b.plane(kind, channel: channel), a.frames * 2) != 0 {
                return false
            }
        }
        return true
    }

    static func touch(_ url: URL, secondsAgo: TimeInterval) {
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-secondsAgo)], ofItemAtPath: url.path)
    }

    @Test func storedStemsComeBackEqual() {
        let root = StemWavTests.Folder()
        let cache = StemCache(root: root.url)
        #expect(cache.folder.lastPathComponent.hasPrefix(StemCache.folderPrefix))
        #expect(cache.load(key: "abc", frames: 5_000) == nil)
        let original = Self.stems(frames: 5_000, seed: 3)
        cache.store(original, key: "abc")
        let back = cache.load(key: "abc", frames: 5_000)
        #expect(back.map { Self.same($0, original) } == true)
        #expect(cache.usedBytes == 16 + 5_000 * 12)
    }

    @Test func aChangedFileGetsANewKey() throws {
        let root = StemWavTests.Folder()
        let file = root.url.appendingPathComponent("faixa.mp3")
        try Data(repeating: 1, count: 100).write(to: file)
        Self.touch(file, secondsAgo: 500)
        let first = StemCache.key(for: file, maxSeconds: 900)
        #expect(first != nil)
        #expect(StemCache.key(for: file, maxSeconds: 900) == first)
        // O deck lendo menos da faixa dá outros stems.
        #expect(StemCache.key(for: file, maxSeconds: 60) != first)
        Self.touch(file, secondsAgo: 100)
        let touched = StemCache.key(for: file, maxSeconds: 900)
        #expect(touched != first)
        try Data(repeating: 1, count: 101).write(to: file)
        Self.touch(file, secondsAgo: 100)
        #expect(StemCache.key(for: file, maxSeconds: 900) != touched)
        #expect(StemCache.key(for: root.url.appendingPathComponent("sumiu.mp3"), maxSeconds: 900) == nil)
    }

    @Test func wrongLengthIsIgnored() {
        let root = StemWavTests.Folder()
        let cache = StemCache(root: root.url)
        cache.store(Self.stems(frames: 2_000, seed: 1), key: "k")
        #expect(cache.load(key: "k", frames: 2_001) == nil)
        #expect(cache.load(key: "k", frames: 2_000) != nil)
    }

    @Test func aBrokenFileIsIgnored() throws {
        let root = StemWavTests.Folder()
        let cache = StemCache(root: root.url)
        cache.store(Self.stems(frames: 2_000, seed: 1), key: "k")
        let file = cache.fileURL(for: "k")
        let data = try Data(contentsOf: file)
        try data.prefix(data.count / 2).write(to: file)
        #expect(cache.load(key: "k", frames: 2_000) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // Cabeçalho errado, tamanho certo.
        try Data(repeating: 0, count: data.count).write(to: file)
        #expect(cache.load(key: "k", frames: 2_000) == nil)
    }

    @Test func oldestLeavesWhenFull() {
        let root = StemWavTests.Folder()
        let one = Int64(16 + 1_000 * 12)
        let cache = StemCache(root: root.url, limit: one * 3 + 10, margin: 0)
        for (index, key) in ["a", "b", "c"].enumerated() {
            cache.store(Self.stems(frames: 1_000, seed: index), key: key)
            Self.touch(cache.fileURL(for: key), secondsAgo: TimeInterval(300 - index * 10))
        }
        #expect(cache.usedBytes == one * 3)
        // Ler "a" faz dele o mais recente: quem sai para o quarto entrar é o "b".
        #expect(cache.load(key: "a", frames: 1_000) != nil)
        cache.store(Self.stems(frames: 1_000, seed: 9), key: "d")
        #expect(cache.load(key: "b", frames: 1_000) == nil)
        #expect(cache.load(key: "a", frames: 1_000) != nil)
        #expect(cache.load(key: "c", frames: 1_000) != nil)
        #expect(cache.load(key: "d", frames: 1_000) != nil)
        #expect(cache.usedBytes == one * 3)
    }

    @Test func tooBigForTheLimitIsNotStored() {
        let root = StemWavTests.Folder()
        let cache = StemCache(root: root.url, limit: 1_000, margin: 0)
        cache.store(Self.stems(frames: 1_000, seed: 1), key: "grande")
        #expect(cache.load(key: "grande", frames: 1_000) == nil)
        #expect(cache.usedBytes == 0)
    }

    @Test func aFullDiskSkipsTheStore() {
        let root = StemWavTests.Folder()
        // Exige mais espaço livre do que qualquer disco tem: nada é guardado, e nada quebra.
        let cache = StemCache(root: root.url, margin: Int64.max / 4)
        cache.store(Self.stems(frames: 1_000, seed: 1), key: "k")
        #expect(cache.load(key: "k", frames: 1_000) == nil)
    }

    @Test func removeAllDeletesTheFolder() {
        let root = StemWavTests.Folder()
        let cache = StemCache(root: root.url)
        cache.store(Self.stems(frames: 100, seed: 1), key: "k")
        #expect(FileManager.default.fileExists(atPath: cache.folder.path))
        cache.removeAll()
        #expect(!FileManager.default.fileExists(atPath: cache.folder.path))
        // Depois de apagada, guardar de novo não quebra (a pasta é refeita).
        cache.store(Self.stems(frames: 100, seed: 1), key: "k")
        #expect(cache.load(key: "k", frames: 100) != nil)
        cache.removeAll()
    }

    @Test func staleFoldersAreRemoved() throws {
        let root = StemWavTests.Folder()
        let manager = FileManager.default
        let old = root.url.appendingPathComponent(StemCache.folderPrefix + "velha")
        let fresh = root.url.appendingPathComponent(StemCache.folderPrefix + "nova")
        let other = root.url.appendingPathComponent("outra-coisa")
        for folder in [old, fresh, other] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        Self.touch(old, secondsAgo: 7_200)
        Self.touch(other, secondsAgo: 7_200)
        StemCache.removeStale(in: root.url, olderThan: 3_600)
        #expect(!manager.fileExists(atPath: old.path))
        #expect(manager.fileExists(atPath: fresh.path))
        #expect(manager.fileExists(atPath: other.path))
    }

    @Test func foldersOfAClosedAppLeaveAtOnce() throws {
        let root = StemWavTests.Folder()
        let manager = FileManager.default
        // A pasta leva o número do processo que a criou: se ele não existe mais (o app foi fechado à força),
        // a pasta sai na hora, sem esperar uma hora. Até 2 GB não podem ficar esquecidos num disco curto.
        let dead = root.url.appendingPathComponent(StemCache.folderPrefix + "999999-de-um-app-que-fechou")
        try manager.createDirectory(at: dead, withIntermediateDirectories: true)
        let live = StemCache(root: root.url)
        #expect(live.folder.lastPathComponent.hasPrefix(StemCache.folderPrefix + "\(ProcessInfo.processInfo.processIdentifier)-"))
        StemCache.removeStale(in: root.url, olderThan: 3_600)
        #expect(!manager.fileExists(atPath: dead.path))
        #expect(manager.fileExists(atPath: live.folder.path))
    }
}
