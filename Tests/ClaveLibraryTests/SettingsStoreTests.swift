import ClaveEngine
import Foundation
import Testing
@testable import ClaveLibrary

@Test func settingsStartWithDefaults() throws {
    let settings = SettingsStore(db: try Database.inMemory())
    #expect(settings.keyDisplay == .code)
    #expect(settings.appearance == .system)
    #expect(settings.volume == 0.8)
}

@Test func settingsSurviveReopening() throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("clave-settings-\(UUID().uuidString)")
        .appendingPathComponent("clave.sqlite")
    do {
        let settings = SettingsStore(db: try Database(url: url))
        settings.keyDisplay = .both
        settings.appearance = .dark
        settings.volume = 0.35
    }
    let reopened = SettingsStore(db: try Database(url: url))
    #expect(reopened.keyDisplay == .both)
    #expect(reopened.appearance == .dark)
    #expect(reopened.volume == 0.35)
}

@Test func volumeStaysBetweenZeroAndOne() throws {
    let settings = SettingsStore(db: try Database.inMemory())
    settings.volume = 3
    #expect(settings.volume == 1)
    settings.volume = -1
    #expect(settings.volume == 0)
}
