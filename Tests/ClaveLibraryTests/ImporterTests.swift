import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

@Test func findsOnlyVisibleAudioFilesInSubfolders() throws {
    let folder = try TestAudio.temporaryFolder()
    try TestAudio.touch("a.mp3", in: folder)
    try TestAudio.touch("sub/b.WAV", in: folder)
    try TestAudio.touch("c.txt", in: folder)
    try TestAudio.touch(".oculto.mp3", in: folder)
    try TestAudio.touch("sub/d.flac", in: folder)
    let found = Importer.audioFiles(in: [folder]).map(\.lastPathComponent)
    #expect(Set(found) == ["a.mp3", "b.WAV", "d.flac"])
    #expect(found.count == 3)
}

@Test func sameFileGivenTwiceIsListedOnce() throws {
    let folder = try TestAudio.temporaryFolder()
    let a = try TestAudio.touch("a.mp3", in: folder)
    try TestAudio.touch("b.m4a", in: folder)
    let found = Importer.audioFiles(in: [folder, folder, a])
    #expect(found.count == 2)
}

@Test func acceptsEverySupportedFormat() throws {
    let folder = try TestAudio.temporaryFolder()
    for name in ["1.mp3", "2.wav", "3.aif", "4.aiff", "5.m4a", "6.flac", "7.ogg", "8.pdf", "9.opus"] {
        try TestAudio.touch(name, in: folder)
    }
    // OGG entrou na fase 3 (decodificador embutido).
    #expect(Set(Importer.audioFiles(in: [folder]).map(\.pathExtension)) == ["mp3", "wav", "aif", "aiff", "m4a", "flac", "ogg"])
}

@Test func importingTheSameFolderTwiceAddsNothingNew() async throws {
    let folder = try TestAudio.temporaryFolder()
    try TestAudio.writeWav(named: "um.wav", in: folder)
    try TestAudio.writeWav(named: "dois.wav", in: folder)
    let store = TrackStore(db: try Database.inMemory())

    let first = try await Importer.importFiles([folder], into: store)
    #expect(first.added.count == 2)
    #expect(first.duplicates == 0)

    let second = try await Importer.importFiles([folder], into: store)
    #expect(second.added.isEmpty)
    #expect(second.duplicates == 2)
    #expect(try store.counts().all == 2)
}

@Test func untaggedFileUsesItsNameAsTitle() async throws {
    let folder = try TestAudio.temporaryFolder()
    let url = try TestAudio.writeWav(named: "Minha Faixa.wav", in: folder, seconds: 2)
    let (metadata, duration) = await MetadataReader.read(url: url)
    #expect(metadata.title == "Minha Faixa")
    #expect(abs(duration - 2) < 0.05)

    let store = TrackStore(db: try Database.inMemory())
    let summary = try await Importer.importFiles([url], into: store)
    let addedID = try #require(summary.added.first)
    let track = try #require(try store.track(id: addedID))
    #expect(track.title == "Minha Faixa")
    #expect(abs(track.duration - 2) < 0.05)
    #expect(track.state == .queued)
}

@Test func unreadableFileStillGetsATitleAndZeroDuration() async throws {
    let folder = try TestAudio.temporaryFolder()
    let url = try TestAudio.touch("quebrado.mp3", in: folder)
    let (metadata, duration) = await MetadataReader.read(url: url)
    #expect(metadata.title == "quebrado")
    #expect(duration == 0)
}

@Test func filesThatAreNotAudioAreCountedAsIgnored() async throws {
    let folder = try TestAudio.temporaryFolder()
    let text = try TestAudio.touch("notas.txt", in: folder)
    let store = TrackStore(db: try Database.inMemory())
    let summary = try await Importer.importFiles([text], into: store)
    #expect(summary.added.isEmpty)
    #expect(summary.ignored == 1)
    #expect(try store.counts().all == 0)
}
