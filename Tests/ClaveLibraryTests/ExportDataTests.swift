import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

private func stores() throws -> (tracks: TrackStore, playlists: PlaylistStore, settings: SettingsStore) {
    let db = try Database.inMemory()
    return (TrackStore(db: db), PlaylistStore(db: db), SettingsStore(db: db))
}

@Test func gathersTracksWithCues() throws {
    let all = try stores()
    let analysed = try addTrack(all.tracks, "Analisada", analysis: sampleAnalysis(cueTimes: [0, 32, 64]))
    let raw = try addTrack(all.tracks, "Crua")
    let gathered = try ExportData.tracks(all.tracks)
    #expect(gathered.map(\.track.id) == [analysed.id, raw.id])
    #expect(gathered.map(\.cues.count) == [3, 0])
    #expect(gathered[0].cues.map(\.time) == [0, 32, 64])
}

@Test func gathersPlaylistTreeInSavedOrder() throws {
    let all = try stores()
    let a = try addTrack(all.tracks, "A"), b = try addTrack(all.tracks, "B")
    let folder = try all.playlists.create(name: "Sets", isFolder: true)
    let opening = try all.playlists.create(name: "Abertura", emoji: "🔥", parentID: folder.id)
    let loose = try all.playlists.create(name: "Solta")
    try all.playlists.add(trackIDs: [b.id, a.id], to: opening.id)
    try all.playlists.add(trackIDs: [a.id], to: loose.id)

    let tree = try ExportData.playlists(all.playlists, all.tracks)
    #expect(tree.map(\.name) == ["Sets", "Solta"])
    #expect(tree[0].isFolder)
    #expect(tree[0].trackIDs.isEmpty)
    #expect(tree[0].children.map(\.name) == ["🔥 Abertura"])
    #expect(tree[0].children[0].trackIDs == [b.id, a.id])
    #expect(tree[1].trackIDs == [a.id])
    #expect(!tree[1].isFolder)
}

@Test func exportSettingsPersistAndDefaultToSafeChoices() throws {
    let all = try stores()
    let defaults = all.settings.exportSettings
    #expect(defaults.rekordbox.replaceExistingCues == false)
    #expect(defaults.rekordbox.cueKind == .hot)
    #expect(defaults.rekordbox.includePlaylists)
    #expect(defaults.seratoEnabled == false)
    #expect(defaults.traktorEnabled == false)
    #expect(defaults.rekordboxXMLPath == "")

    var changed = defaults
    changed.rekordbox.cueKind = .both
    changed.rekordbox.replaceExistingCues = true
    changed.rekordboxXMLPath = "/Users/dj/rekordbox.xml"
    changed.seratoEnabled = true
    all.settings.exportSettings = changed
    #expect(all.settings.exportSettings == changed)
}
