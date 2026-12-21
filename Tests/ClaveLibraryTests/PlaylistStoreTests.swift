import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

private func makeStores() throws -> (tracks: TrackStore, playlists: PlaylistStore) {
    let db = try Database.inMemory()
    return (TrackStore(db: db), PlaylistStore(db: db))
}

private func playlistTitles(_ tracks: TrackStore, _ playlistID: Int64) throws -> [String] {
    var filter = TrackFilter()
    filter.list = .playlist(playlistID)
    return try tracks.tracks(filter, sort: .playlistPosition, ascending: true).map(\.title)
}

@Test func foldersHoldPlaylistsWithEmoji() throws {
    let (_, playlists) = try makeStores()
    let gigs = try playlists.create(name: "Gigs", isFolder: true)
    try playlists.create(name: "House", emoji: "🎵", parentID: gigs.id)
    try playlists.create(name: "Chill")

    let tree = try playlists.tree()
    #expect(tree.count == 2)
    let folder = try #require(tree.first { $0.playlist.name == "Gigs" })
    #expect(folder.playlist.isFolder)
    #expect(folder.children?.count == 1)
    #expect(folder.children?.first?.playlist.emoji == "🎵")
    #expect(folder.children?.first?.children == nil)          // playlist comum não tem filhos
    let chill = try #require(tree.first { $0.playlist.name == "Chill" })
    #expect(chill.children == nil)
}

@Test func emptyFolderHasAnEmptyChildList() throws {
    let (_, playlists) = try makeStores()
    try playlists.create(name: "Vazia", isFolder: true)
    #expect(try playlists.tree().first?.children == [])
}

@Test func creatingInsideAPlaylistOrWithBlankNameFails() throws {
    let (_, playlists) = try makeStores()
    let plain = try playlists.create(name: "Comum")
    #expect(throws: PlaylistError.parentIsNotFolder) { try playlists.create(name: "Filha", parentID: plain.id) }
    #expect(throws: PlaylistError.emptyName) { try playlists.create(name: "   ") }
    #expect(throws: PlaylistError.emptyName) { try playlists.rename(id: plain.id, name: "", emoji: "") }
}

@Test func movingAFolderIntoItsDescendantFails() throws {
    let (_, playlists) = try makeStores()
    let a = try playlists.create(name: "A", isFolder: true)
    let b = try playlists.create(name: "B", parentID: a.id, isFolder: true)
    let c = try playlists.create(name: "C", parentID: b.id, isFolder: true)
    #expect(throws: PlaylistError.wouldCreateCycle) { try playlists.move(id: a.id, toParent: c.id) }
    #expect(throws: PlaylistError.wouldCreateCycle) { try playlists.move(id: a.id, toParent: a.id) }
}

@Test func renameAndMoveUpdateTheTree() throws {
    let (_, playlists) = try makeStores()
    let folder = try playlists.create(name: "Pasta", isFolder: true)
    let list = try playlists.create(name: "Lista")
    try playlists.rename(id: list.id, name: "  Nova  ", emoji: "🔥")
    try playlists.move(id: list.id, toParent: folder.id)
    let tree = try playlists.tree()
    #expect(tree.count == 1)
    #expect(tree[0].children?.first?.playlist.name == "Nova")
    #expect(tree[0].children?.first?.playlist.emoji == "🔥")
    try playlists.move(id: list.id, toParent: nil)
    #expect(try playlists.tree().count == 2)
}

@Test func tracksKeepTheirOrderAndCanBeMoved() throws {
    let (tracks, playlists) = try makeStores()
    let a = try addTrack(tracks, "a"), b = try addTrack(tracks, "b"), c = try addTrack(tracks, "c")
    let list = try playlists.create(name: "Set")
    try playlists.add(trackIDs: [a.id, b.id, c.id], to: list.id)
    try playlists.add(trackIDs: [b.id], to: list.id)                  // repetida: ignorada
    #expect(try playlistTitles(tracks, list.id) == ["a", "b", "c"])
    #expect(try playlists.tree().first?.playlist.trackCount == 3)

    try playlists.moveTrack(in: list.id, from: 2, to: 0)
    var filter = TrackFilter()
    filter.list = .playlist(list.id)
    let ordered = try tracks.tracks(filter, sort: .playlistPosition, ascending: true)
    #expect(ordered.map(\.title) == ["c", "a", "b"])
    #expect(ordered.map(\.playlistPosition) == [1, 2, 3])
}

@Test func movingATrackToAnInvalidPositionChangesNothing() throws {
    let (tracks, playlists) = try makeStores()
    let a = try addTrack(tracks, "a"), b = try addTrack(tracks, "b")
    let list = try playlists.create(name: "Set")
    try playlists.add(trackIDs: [a.id, b.id], to: list.id)
    try playlists.moveTrack(in: list.id, from: 5, to: 0)
    try playlists.moveTrack(in: list.id, from: 0, to: 9)
    #expect(try playlistTitles(tracks, list.id) == ["b", "a"])       // "to" além do fim vale como o fim
}

@Test func removingTracksFromAPlaylistClosesTheGap() throws {
    let (tracks, playlists) = try makeStores()
    let a = try addTrack(tracks, "a"), b = try addTrack(tracks, "b"), c = try addTrack(tracks, "c")
    let list = try playlists.create(name: "Set")
    try playlists.add(trackIDs: [a.id, b.id, c.id], to: list.id)
    try playlists.remove(trackIDs: [b.id], from: list.id)
    var filter = TrackFilter()
    filter.list = .playlist(list.id)
    let ordered = try tracks.tracks(filter, sort: .playlistPosition, ascending: true)
    #expect(ordered.map(\.title) == ["a", "c"])
    #expect(ordered.map(\.playlistPosition) == [1, 2])
    #expect(try tracks.counts().all == 3)                              // continua na coleção
}

@Test func addingTracksToAFolderFails() throws {
    let (tracks, playlists) = try makeStores()
    let a = try addTrack(tracks, "a")
    let folder = try playlists.create(name: "Pasta", isFolder: true)
    #expect(throws: PlaylistError.isFolder) { try playlists.add(trackIDs: [a.id], to: folder.id) }
}

@Test func deletingAFolderDeletesChildrenButKeepsTracks() throws {
    let (tracks, playlists) = try makeStores()
    let a = try addTrack(tracks, "a")
    let folder = try playlists.create(name: "Pasta", isFolder: true)
    let child = try playlists.create(name: "Filha", parentID: folder.id)
    try playlists.add(trackIDs: [a.id], to: child.id)
    try playlists.delete(id: folder.id)
    #expect(try playlists.tree().isEmpty)
    #expect(try tracks.tracks(TrackFilter()).map(\.title) == ["a"])
}

@Test func removingATrackFromTheCollectionRemovesItFromPlaylists() throws {
    let (tracks, playlists) = try makeStores()
    let a = try addTrack(tracks, "a"), b = try addTrack(tracks, "b"), c = try addTrack(tracks, "c")
    let list = try playlists.create(name: "Set")
    try playlists.add(trackIDs: [a.id, b.id, c.id], to: list.id)
    try tracks.remove(ids: [a.id])
    #expect(try playlists.tree().first?.playlist.trackCount == 2)
    var filter = TrackFilter()
    filter.list = .playlist(list.id)
    let ordered = try tracks.tracks(filter, sort: .playlistPosition, ascending: true)
    #expect(ordered.map(\.title) == ["b", "c"])
    #expect(ordered.map(\.playlistPosition) == [1, 2])
}
