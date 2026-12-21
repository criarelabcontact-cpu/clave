import ClaveStems
import Foundation
import Testing

struct DiskSpaceTests {
    @Test func aZeroFromOtherDiskFormatsIsNotBelieved() {
        // Em discos que não são no formato da Apple (exFAT, HFS+, FAT: o caso de muito HD externo), o sistema
        // responde 0 à pergunta "quanto há livre para coisas importantes". Aí vale a outra medida.
        #expect(DiskSpace.usable(important: 0, plain: 300_000_000) == 300_000_000)
        #expect(DiskSpace.usable(important: -1, plain: 5_000) == 5_000)
        #expect(DiskSpace.usable(important: nil, plain: 7_000) == 7_000)
        // No disco interno, a medida "para coisas importantes" é a que conta (inclui o que o sistema pode liberar).
        #expect(DiskSpace.usable(important: 9_000, plain: 4_000) == 9_000)
        // Sem resposta nenhuma, não se sabe: quem pergunta segue sem conferir.
        #expect(DiskSpace.usable(important: nil, plain: nil) == nil)
        #expect(DiskSpace.usable(important: 0, plain: nil) == nil)
        // Disco de verdade cheio: as duas medidas dizem zero.
        #expect(DiskSpace.usable(important: 0, plain: 0) == 0)
    }

    @Test func thisDiskHasAnAnswer() {
        let free = DiskSpace.free(at: FileManager.default.temporaryDirectory)
        #expect((free ?? 0) > 0)
    }
}
