import ClaveEngine
import ClaveLibrary
import Foundation
import Testing
@testable import ClaveApp

@MainActor
@Test func editingOneTrackUpdatesTableAndMarksPending() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas"])
    let model = library.model
    model.selection = [library.ids[0]]
    #expect(model.selectedTracks.map(\.title) == ["Uma"])

    var edit = TrackEdit()
    edit.title = "Nova"
    edit.key = MusicalKey(code: "5A")
    model.applyEdit(edit)

    let track = try library.track(0)
    #expect(track.title == "Nova")
    #expect(track.key == MusicalKey(code: "5A"))
    #expect(track.manualFields == [.title, .key])
    #expect(track.pendingWrite)
    #expect(try library.track(1).pendingWrite == false)
    #expect(model.counts.pendingWrite == 1)
}

@MainActor
@Test func editingSeveralTracksAtOnce() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas", "Três"])
    let model = library.model
    model.selection = [library.ids[0], library.ids[2]]
    var edit = TrackEdit()
    edit.genre = "House"
    edit.artist = "Coletânea"
    model.applyEdit(edit)
    #expect(try library.track(0).genre == "House")
    #expect(try library.track(2).artist == "Coletânea")
    #expect(try library.track(1).genre == "")
    #expect(model.genres == ["House"])
}

@MainActor
@Test func resetToDetectedRestoresKey() throws {
    let library = try TestLibrary(titles: ["Uma"])
    let model = library.model
    model.selection = [library.ids[0]]
    var edit = TrackEdit()
    edit.key = MusicalKey(code: "5A")
    edit.bpm = 62
    model.applyEdit(edit)
    #expect(model.detectedValues(for: library.ids[0]) == AppModel.DetectedValues(key: MusicalKey(code: "6A"), bpm: 124, energy: 6))

    model.resetToDetected(.key)
    let track = try library.track(0)
    #expect(track.key == MusicalKey(code: "6A"))
    #expect(track.bpm == 62)
    #expect(track.manualFields == [.bpm])
}

@MainActor
@Test func pendingListShowsOnlyPendingTracks() throws {
    let library = try TestLibrary(titles: ["Uma", "Duas", "Três"])
    let model = library.model
    #expect(model.counts.pendingWrite == 0)
    model.selection = [library.ids[1]]
    var edit = TrackEdit()
    edit.comment = "anotação"
    model.applyEdit(edit)

    model.sidebarSelection = .pendingWrite
    #expect(model.tracks.map(\.id) == [library.ids[1]])
    #expect(model.listTitle == "A gravar nos arquivos")
}

@MainActor
@Test func loadedPanelFollowsEdit() throws {
    let library = try TestLibrary(titles: ["Uma"])
    let model = library.model
    model.player.volume = 0
    model.load(trackID: library.ids[0], autoplay: false)
    model.selection = [library.ids[0]]
    var edit = TrackEdit()
    edit.title = "Outro nome"
    model.applyEdit(edit)
    #expect(model.loadedTrack?.title == "Outro nome")
}

@MainActor
@Test func editWithoutSelectionDoesNothing() throws {
    let library = try TestLibrary(titles: ["Uma"])
    var edit = TrackEdit()
    edit.title = "Não devia"
    library.model.applyEdit(edit)
    #expect(try library.track(0).title == "Uma")
    #expect(library.model.counts.pendingWrite == 0)
}


@MainActor
@Test func editGoesToTheTrackThePanelWasShowing() throws {
    // O dono digita no campo da faixa A e clica na faixa B: a edição é da A.
    let library = try TestLibrary(titles: ["A", "B"])
    let model = library.model
    model.selection = [library.ids[1]]
    var edit = TrackEdit()
    edit.title = "Era da A"
    model.applyEdit(edit, to: [library.ids[0]])
    #expect(try library.track(0).title == "Era da A")
    #expect(try library.track(1).title == "B")
}
