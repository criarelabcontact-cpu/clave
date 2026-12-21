import Testing
@testable import ClaveEngine

@Test func codesMatchTheWheel() {
    #expect(MusicalKey(tonic: 7, isMinor: true).code == "6A")
    #expect(MusicalKey(tonic: 7, isMinor: true).name == "Gm")
    #expect(MusicalKey(tonic: 3, isMinor: true).code == "2A")
    #expect(MusicalKey(tonic: 3, isMinor: true).name == "D#m")
    #expect(MusicalKey(tonic: 7, isMinor: false).code == "9B")
    #expect(MusicalKey(tonic: 0, isMinor: false).code == "8B")
    #expect(MusicalKey(tonic: 9, isMinor: true).code == "8A")
    #expect(Set(MusicalKey.all.map(\.code)).count == 24)
}

@Test func compatibleKeysWrapAround() {
    let k = MusicalKey(code: "12A")!
    #expect(Set(k.compatibleKeys.map(\.code)) == ["12A", "11A", "1A", "12B"])
}

@Test func parsesPaddedAndLowercase() {
    #expect(MusicalKey(code: "05a")?.code == "5A")
    #expect(MusicalKey(code: "13A") == nil)
    #expect(MusicalKey(code: "5A")!.paddedCode == "05A")
    #expect(MusicalKey(code: "8A")!.text(.both) == "8A · Am")
}

@Test func allKeysAreInWheelOrder() {
    #expect(MusicalKey.all.prefix(4).map(\.code) == ["1A", "1B", "2A", "2B"])
    #expect(MusicalKey.all.last?.code == "12B")
    #expect(MusicalKey(index: 21) == MusicalKey(tonic: 9, isMinor: true))
    #expect(MusicalKey(index: 24) == nil)
}
