import ClaveStems
import Foundation
import Testing

struct StemWavTests {
    /// Uma pasta temporária só deste teste, apagada no fim.
    final class Folder {
        let url: URL
        init() {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("clave-tests-stems-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    static func samples(_ data: Data) -> [Int16] {
        let body = data.dropFirst(44)
        return body.withUnsafeBytes { raw in Array(raw.bindMemory(to: Int16.self)) }
    }

    static func field<T: FixedWidthInteger>(_ data: Data, _ offset: Int, _ type: T.Type) -> T {
        data.subdata(in: offset..<offset + MemoryLayout<T>.size).withUnsafeBytes { $0.loadUnaligned(as: T.self) }
    }

    @Test func writesAPlayableSixteenBitFile() throws {
        let folder = Folder()
        let frames = 1_000
        let stems = StemSet(frames: frames)
        for index in 0..<frames {
            stems.plane(.voice, channel: 0)[index] = Int16(index)
            stems.plane(.voice, channel: 1)[index] = Int16(-index)
        }
        let mix = [Float](repeating: 0, count: frames)
        let url = folder.url.appendingPathComponent("voz.wav")
        try StemWav.write(.voice, stems: stems, left: mix, right: mix, to: url)
        let data = try Data(contentsOf: url)
        #expect(data.count == 44 + 4_000)
        #expect(Int64(data.count) == StemWav.byteCount(frames: frames))
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: data.subdata(in: 8..<16), as: UTF8.self) == "WAVEfmt ")
        #expect(Self.field(data, 4, UInt32.self) == 36 + 4_000)
        #expect(Self.field(data, 20, UInt16.self) == 1)             // PCM
        #expect(Self.field(data, 22, UInt16.self) == 2)             // canais
        #expect(Self.field(data, 24, UInt32.self) == 44_100)
        #expect(Self.field(data, 34, UInt16.self) == 16)            // bits
        #expect(Self.field(data, 40, UInt32.self) == 4_000)
        let written = Self.samples(data)
        #expect(written.count == 2_000)
        #expect(written[0] == 0 && written[2] == 1 && written[3] == -1 && written[1_998] == 999 && written[1_999] == -999)
    }

    @Test func melodyIsTheMixMinusTheRest() throws {
        let folder = Folder()
        let frames = 4
        let stems = StemSet(frames: frames)
        let left: [Float] = [0.5, -0.25, 1.0, 0.0]
        let right: [Float] = [0.1, 0.2, -1.0, 2.0]          // o último passa do máximo: conta como 1,0
        let voice: [Int16] = [1_000, -2_000, 3_000, 0]
        let bass: [Int16] = [100, 200, -300, 0]
        let drums: [Int16] = [10, 20, 30, -32_767]
        for index in 0..<frames {
            for channel in 0..<2 {
                stems.plane(.voice, channel: channel)[index] = voice[index]
                stems.plane(.bass, channel: channel)[index] = bass[index]
                stems.plane(.drums, channel: channel)[index] = drums[index]
            }
        }
        let url = folder.url.appendingPathComponent("melodia.wav")
        try StemWav.write(.melody, stems: stems, left: left, right: right, to: url)
        let written = Self.samples(try Data(contentsOf: url))
        func expected(_ mix: Float, _ index: Int) -> Int16 {
            let whole = Int((max(-1, min(1, mix)) * 32_767).rounded())
            return Int16(max(-32_767, min(32_767, whole - Int(voice[index]) - Int(bass[index]) - Int(drums[index]))))
        }
        for index in 0..<frames {
            #expect(written[index * 2] == expected(left[index], index))
            #expect(written[index * 2 + 1] == expected(right[index], index))
        }
        // 1,0 − (−1,0) passaria do máximo: fica preso nele.
        #expect(written[7] == 32_767)
    }

    @Test func refusesToReplaceAFile() throws {
        let folder = Folder()
        let url = folder.url.appendingPathComponent("baixo.wav")
        try Data("meu arquivo".utf8).write(to: url)
        let stems = StemSet(frames: 10)
        let mix = [Float](repeating: 0, count: 10)
        #expect(throws: StemWav.Failure.exists) {
            try StemWav.write(.bass, stems: stems, left: mix, right: mix, to: url)
        }
        #expect(try Data(contentsOf: url) == Data("meu arquivo".utf8))
        // E não sobra arquivo provisório na pasta.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["baixo.wav"])
    }
}
