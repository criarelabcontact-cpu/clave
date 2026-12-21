import Foundation
import Testing
@testable import ClaveTags

/// Monta o conteúdo do quadro como o Serato grava: 01 01 + base64 sem "=" + zeros.
private func frame(payload: [UInt8], extra: String = "") -> Data {
    let text = Data(payload).base64EncodedString().replacingOccurrences(of: "=", with: "") + extra
    return Data([1, 1] + Array(text.utf8) + [0, 0, 0])
}

private func geob(_ description: String, _ data: [UInt8]) -> ID3Frame {
    ID3Frame(id: "GEOB", data: Data([0] + Array("application/octet-stream".utf8) + [0, 0] + Array(description.utf8) + [0] + data))
}

@Test func decodesTheDocumentedExample() throws {
    // O exemplo da descrição pública do formato: uma cor e a trava de BPM.
    let payload: [UInt8] = [1, 1] + Array("COLOR".utf8) + [0, 0, 0, 0, 4, 0, 0xFF, 0xFF, 0xFF]
        + Array("BPMLOCK".utf8) + [0, 0, 0, 0, 1, 0] + [0]
    let markers = try SeratoMarkers2(frameData: frame(payload: payload))
    #expect(markers.entries == [
        SeratoMarkers2.Entry(type: "COLOR", data: Data([0, 0xFF, 0xFF, 0xFF])),
        SeratoMarkers2.Entry(type: "BPMLOCK", data: Data([0])),
    ])
    #expect(markers.cues.isEmpty)
    // Às vezes o Serato grava um caractere a mais no base64; isso não pode impedir a leitura.
    #expect(try SeratoMarkers2(frameData: frame(payload: payload, extra: "A")).entries.count == 2)
    #expect(throws: TagError.self) { try SeratoMarkers2(frameData: Data([9, 9, 65, 65])) }
}

@Test func markers2RoundTrip() throws {
    var markers = SeratoMarkers2()
    let cues = [
        SeratoMarkers2.Cue(index: 0, milliseconds: 0, name: ""),
        SeratoMarkers2.Cue(index: 1, milliseconds: 30_250, name: "Entrada"),
        SeratoMarkers2.Cue(index: 2, milliseconds: 4_000_000, name: "Refrão 🎧"),
    ]
    markers.replaceCues(cues)
    let back = try SeratoMarkers2(frameData: markers.frameData())
    #expect(back.cues == cues)
    #expect(back == markers)
    // Uma entrada CUE tem o formato descrito: 00, índice, posição em ms, 00, cor, 00 00, nome, 00.
    let second = try #require(back.entries.filter { $0.type == "CUE" }.dropFirst().first)
    #expect([UInt8](second.data.prefix(7)) == [0, 1, 0, 0, 0x76, 0x2A, 0])
    #expect(second.data.count == 12 + "Entrada".utf8.count + 1)
    #expect(second.data.last == 0)
    // Arquivo novo: nasce com a cor e a trava de BPM no lugar em que o Serato põe.
    #expect(back.entries.map(\.type) == ["COLOR", "CUE", "CUE", "CUE", "BPMLOCK"])
}

@Test func frameIsPaddedTo470AndWrappedAt72() throws {
    var small = SeratoMarkers2()
    small.replaceCues([SeratoMarkers2.Cue(index: 0, milliseconds: 1000, name: "")])
    #expect(small.frameData().count == 470)
    #expect(small.frameData().prefix(2) == Data([1, 1]))

    var big = SeratoMarkers2()
    big.replaceCues((0..<8).map { SeratoMarkers2.Cue(index: $0, milliseconds: $0 * 1000, name: String(repeating: "nome comprido ", count: 6)) })
    let data = big.frameData()
    #expect(data.count > 470)
    let lines = String(decoding: data.dropFirst(2), as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
    #expect(lines.count > 2)
    #expect(lines.dropLast().allSatisfy { $0.count == 72 })
    #expect((lines.last?.count ?? 99) <= 72)
    #expect(!String(decoding: data, as: UTF8.self).contains("="))
    #expect(try SeratoMarkers2(frameData: data).cues.count == 8)
}

@Test func replaceCuesKeepsOtherEntries() throws {
    let loop = SeratoMarkers2.Entry(type: "LOOP", data: Data([0, 0, 0, 0, 0, 1, 0, 0, 8, 0x26, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0x27, 0xAA, 0xE1, 0, 0, 0]))
    var markers = SeratoMarkers2()
    markers.entries = [
        SeratoMarkers2.Entry(type: "COLOR", data: Data([0, 0x99, 0xFF, 0x99])),
        SeratoMarkers2.Entry(type: "CUE", data: Data([0, 0, 0, 0, 0, 9, 0, 0xCC, 0, 0, 0, 0, 0])),
        loop,
        SeratoMarkers2.Entry(type: "BPMLOCK", data: Data([1])),
        SeratoMarkers2.Entry(type: "FUTURO", data: Data([7, 7])),
    ]
    #expect(markers.cues == [SeratoMarkers2.Cue(index: 0, milliseconds: 9, name: "")])
    markers.replaceCues([SeratoMarkers2.Cue(index: 0, milliseconds: 500, name: ""), SeratoMarkers2.Cue(index: 1, milliseconds: 900, name: "")])
    #expect(markers.entries.map(\.type) == ["COLOR", "CUE", "CUE", "LOOP", "BPMLOCK", "FUTURO"])
    #expect(markers.entries.first?.data == Data([0, 0x99, 0xFF, 0x99]))
    #expect(markers.entries[3] == loop)
    #expect(markers.cues.map(\.milliseconds) == [500, 900])
}

@Test func id3KeepsSeratoFramesApart() throws {
    let old = geob("Serato Markers_", [2, 5, 0, 0, 0, 1])
    let overview = geob("Serato Overview", [1, 5, 9, 9, 9])
    var id3 = ID3Tag()
    id3.frames = [old, overview]
    #expect(id3.tagData().seratoMarkers2 == nil)
    #expect(id3.tagData().hasOldSeratoMarkers)

    var markers = SeratoMarkers2()
    markers.replaceCues([SeratoMarkers2.Cue(index: 0, milliseconds: 1500, name: "")])
    var changes = TagChanges()
    changes.seratoMarkers2 = .set(markers.frameData())
    id3.apply(changes)
    let parsed = try #require(try ID3Tag.parse(id3.serialized(padding: 16))).tag
    #expect(parsed.frames.count == 3)
    #expect(parsed.frames[0] == old)
    #expect(parsed.frames[1] == overview)
    #expect(parsed.tagData().seratoMarkers2 == markers.frameData())
    #expect(parsed.tagData().hasOldSeratoMarkers)

    // Gravar de novo troca o quadro, não empilha; apagar tira só ele.
    id3 = parsed
    markers.replaceCues([])
    changes.seratoMarkers2 = .set(markers.frameData())
    id3.apply(changes)
    #expect(id3.frames.count == 3)
    changes.seratoMarkers2 = .remove
    id3.apply(changes)
    #expect(id3.frames == [old, overview])
    #expect(ID3Tag().tagData().hasOldSeratoMarkers == false)
}
