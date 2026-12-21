import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveLibrary

@Test func technicalITunesCommentIsNotTheComment() async throws {
    // O iTunes guarda números de volume num quadro que tecnicamente é "comentário". Isso não é o
    // comentário da faixa e não pode aparecer na tabela nem voltar para o arquivo.
    let folder = try Fixtures.folder()
    let audio = try Data(contentsOf: Fixtures.mp3(in: folder))
    func frame(_ description: String, _ text: String) -> [UInt8] {
        let payload: [UInt8] = [0] + Array("eng".utf8) + Array(description.utf8) + [0] + Array(text.utf8)
        return Array("COMM".utf8) + [0, 0, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF), 0, 0] + payload
    }
    func tagged(_ frames: [UInt8], _ name: String) throws -> URL {
        let size = [UInt8((frames.count >> 21) & 0x7F), UInt8((frames.count >> 14) & 0x7F), UInt8((frames.count >> 7) & 0x7F), UInt8(frames.count & 0x7F)]
        let url = folder.appendingPathComponent(name)
        try (Data([0x49, 0x44, 0x33, 3, 0, 0] + size + frames) + audio).write(to: url)
        return url
    }
    let volume = " 00000A2B 00000A2B 00003F7C 00003F7C 00000000 00000000 00007E86 00007E86 00000000 00000000"
    let onlyTechnical = try tagged(frame("iTunNORM", volume) + frame("iTunSMPB", " 00000000 00000210 00000A2C"), "tecnico.mp3")
    #expect(await MetadataReader.read(url: onlyTechnical).metadata.comment == "")

    let both = try tagged(frame("iTunNORM", volume) + frame("", "nota de verdade"), "os-dois.mp3")
    #expect(await MetadataReader.read(url: both).metadata.comment == "nota de verdade")
}
