import ClaveStems
import ClaveTestSupport
import Foundation
import Testing
@testable import ClaveApp

/// Um modelo de mentira, rápido: a "voz" é a faixa inteira e as outras fontes saem em silêncio.
final class FakeStemModel: StemModel, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var running = 0
    private var mostRunning = 0
    private let shouldFail: Bool
    private let pause: TimeInterval

    init(fails: Bool = false, pause: TimeInterval = 0) {
        shouldFail = fails
        self.pause = pause
    }

    struct Broken: Error {}

    /// Quantos trechos já passaram pelo modelo.
    var calls: Int { lock.withLock { count } }
    /// O máximo de trechos sendo feitos ao mesmo tempo (tem de ser 1).
    var mostAtOnce: Int { lock.withLock { mostRunning } }

    func predict(spec: UnsafePointer<Float>, stems: UnsafeMutablePointer<Float>) throws {
        lock.withLock {
            count += 1
            running += 1
            mostRunning = max(mostRunning, running)
        }
        defer { lock.withLock { running -= 1 } }
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }
        if shouldFail { throw Broken() }
        let plane = StemTransform.bins * StemSeparator.frames
        stems.update(repeating: 0, count: 16 * plane)
        // A voz é a fonte 3: os quatro planos dela (canal × real/imaginária) copiam a entrada.
        (stems + 12 * plane).update(from: spec, count: 4 * plane)
    }
}

/// Um serviço de stems de teste, com a pasta temporária dentro de uma pasta que some no fim.
@MainActor
final class StemBench {
    let model: FakeStemModel
    let service: StemService
    let cache: StemCache
    private let cleanup: FolderCleanup
    private(set) var loads = 0

    init(
        model: FakeStemModel = FakeStemModel(), delay: Duration = .zero, idleRelease: Duration = .seconds(20),
        loadError: Error? = nil
    ) throws {
        let root = try Fixtures.folder()
        cleanup = FolderCleanup(root)
        let cache = StemCache(root: root)
        self.cache = cache
        self.model = model
        service = StemService(cache: cache, delay: delay, idleRelease: idleRelease) {
            if let loadError { throw loadError }
            return model
        }
    }

    /// Meio segundo de ruído: um trecho só.
    static func audio(seed: UInt32 = 5, seconds: Double = 0.5) -> DeckAudio {
        var state = seed
        let samples: [Float] = (0..<Int(seconds * 44_100)).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return (Float(state >> 8) / Float(1 << 24) - 0.5) * 0.6
        }
        return DeckAudio(left: samples, right: samples)
    }
}

/// O que um pedido de stems devolveu, na ordem.
@MainActor
final class StemLog {
    var statuses: [StemStatus] = []
    var results: [StemSet] = []
}

@MainActor
struct StemServiceTests {
    static func request(_ bench: StemBench, id: Int = 0, audio: DeckAudio, key: String? = nil) -> StemLog {
        let log = StemLog()
        bench.service.request(id: id, audio: audio, key: key, update: { log.statuses.append($0) }, done: { log.results.append($0) })
        return log
    }

    @Test func aRequestEndsReady() async throws {
        let bench = try StemBench()
        let audio = StemBench.audio()
        let log = Self.request(bench, audio: audio)
        #expect(log.statuses == [.waiting])
        await bench.service.settle()
        #expect(log.statuses.first == .waiting)
        #expect(log.statuses.contains(.separating(0)))
        #expect(log.statuses.last == .ready)
        #expect(log.results.count == 1)
        #expect(log.results.first?.frames == audio.frames)
        #expect(bench.model.calls == 1)
        // A "voz" do modelo de mentira é a faixa inteira (menos a média, que é quase zero).
        let plane = try #require(log.results.first).plane(.voice, channel: 0)
        let worst = (0..<audio.frames).map { abs(Float(plane[$0]) / StemSet.scale - audio.left[$0]) }.max() ?? 1
        #expect(worst < 0.01)
        bench.service.shutDown()
    }

    @Test func requestsTakeTurns() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.05))
        let first = Self.request(bench, id: 0, audio: StemBench.audio(seed: 1))
        let second = Self.request(bench, id: 1, audio: StemBench.audio(seed: 2))
        await bench.service.settle()
        #expect(first.statuses.last == .ready && second.statuses.last == .ready)
        #expect(first.results.count == 1 && second.results.count == 1)
        #expect(bench.model.calls == 2)
        #expect(bench.model.mostAtOnce == 1)
        bench.service.shutDown()
    }

    @Test func cancelStopsTheWork() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.05))
        let log = Self.request(bench, audio: StemBench.audio(seconds: 30))
        bench.service.cancel(id: 0)
        await bench.service.settle()
        #expect(log.results.isEmpty)
        #expect(!log.statuses.contains(.ready))
        #expect(bench.model.calls <= 1)
        bench.service.shutDown()
    }

    @Test func aNewRequestReplacesTheOldOne() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.02))
        let old = Self.request(bench, audio: StemBench.audio(seed: 1, seconds: 30))
        let newAudio = StemBench.audio(seed: 2)
        let new = Self.request(bench, audio: newAudio)
        await bench.service.settle()
        #expect(old.results.isEmpty)
        #expect(new.results.first?.frames == newAudio.frames)
        #expect(new.statuses.last == .ready)
        bench.service.shutDown()
    }

    @Test func theSameTrackComesFromTheFolder() async throws {
        let bench = try StemBench()
        let audio = StemBench.audio()
        let first = Self.request(bench, audio: audio, key: "faixa")
        await bench.service.settle()
        #expect(bench.model.calls == 1)
        #expect(bench.cache.usedBytes > 0)
        let second = Self.request(bench, id: 1, audio: audio, key: "faixa")
        await bench.service.settle()
        #expect(bench.model.calls == 1)
        #expect(second.statuses.last == .ready)
        #expect(second.statuses.allSatisfy { status in
            if case .separating = status { return false }
            return true
        })
        let a = try #require(first.results.first), b = try #require(second.results.first)
        #expect(memcmp(a.plane(.voice, channel: 0), b.plane(.voice, channel: 0), a.frames * 2) == 0)
        bench.service.shutDown()
    }

    // A fila é de um só: o modelo usa a placa de vídeo inteira e não aguenta duas faixas ao mesmo tempo.

    @Test func aCancelledRequestStillHoldsTheLine() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.04), delay: .milliseconds(60))
        let first = Self.request(bench, id: 0, audio: StemBench.audio(seed: 1, seconds: 40))
        // O segundo pedido é trocado por um terceiro enquanto ainda esperava (a ideia mudou depressa).
        _ = Self.request(bench, id: 1, audio: StemBench.audio(seed: 2, seconds: 20))
        let third = Self.request(bench, id: 1, audio: StemBench.audio(seed: 3, seconds: 20))
        await bench.service.settle()
        #expect(first.statuses.last == .ready && third.statuses.last == .ready)
        #expect(bench.model.mostAtOnce == 1)
        bench.service.shutDown()
    }

    @Test func aTrackFromTheFolderStillHoldsTheLine() async throws {
        let bench = try StemBench(model: FakeStemModel(pause: 0.04))
        let known = StemBench.audio(seed: 7)
        _ = Self.request(bench, id: 0, audio: known, key: "conhecida")
        await bench.service.settle()
        var order: [String] = []
        let long = StemBench.audio(seed: 1, seconds: 40)
        bench.service.request(id: 0, audio: long, key: nil, update: { if $0 == .ready { order.append("longa") } }, done: { _ in })
        // Esta já foi separada: vem da pasta na hora, sem esperar a longa…
        bench.service.request(id: 1, audio: known, key: "conhecida", update: { if $0 == .ready { order.append("da pasta") } }, done: { _ in })
        // …mas a que vem depois dela não fura a fila.
        bench.service.request(id: 2, audio: StemBench.audio(seed: 3, seconds: 20), key: nil, update: { if $0 == .ready { order.append("nova") } }, done: { _ in })
        await bench.service.settle()
        #expect(order == ["da pasta", "longa", "nova"])
        #expect(bench.model.mostAtOnce == 1)
        bench.service.shutDown()
    }

    @Test func theModelLeavesMemoryWhenIdle() async throws {
        // Sem espera para soltar o modelo: ele sai da memória assim que não houver pedido nenhum.
        let bench = try StemBench(model: FakeStemModel(pause: 0.05), delay: .milliseconds(300), idleRelease: .zero)
        let known = StemBench.audio(seed: 7)
        _ = Self.request(bench, id: 0, audio: known, key: "conhecida")
        await bench.service.settle()
        // Uma faixa nova, que usa o modelo.
        var separating = false
        bench.service.request(
            id: 0, audio: StemBench.audio(seed: 1), key: nil,
            update: { if case .separating = $0 { separating = true } }, done: { _ in })
        for _ in 0..<2_000 where !separating { try await Task.sleep(for: .milliseconds(5)) }
        #expect(separating)
        // Com ela no modelo, entra um pedido que vai acabar pela pasta temporária, sem usar o modelo. Quando a
        // primeira termina, este ainda está na fila, e o modelo fica. Quando este termina, alguém tem de
        // lembrar de soltar o modelo: são 2 GB.
        _ = Self.request(bench, id: 1, audio: known, key: "conhecida")
        await bench.service.settle()
        for _ in 0..<1_000 where bench.service.hasLoadedModel { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!bench.service.hasLoadedModel)
        bench.service.shutDown()
    }

    @Test func aMissingModelSaysSo() async throws {
        let bench = try StemBench(loadError: CoreMLStemModel.Failure.missing)
        let log = Self.request(bench, audio: StemBench.audio())
        await bench.service.settle()
        #expect(log.statuses.last == .unavailable("O separador de stems não está instalado."))
        #expect(log.results.isEmpty)
        bench.service.shutDown()
    }

    @Test func aBrokenModelFileSaysSo() async throws {
        let bench = try StemBench(loadError: CoreMLStemModel.Failure.unreadable("x"))
        let log = Self.request(bench, audio: StemBench.audio())
        await bench.service.settle()
        #expect(log.statuses.last == .unavailable("O separador de stems não abriu neste Mac."))
        bench.service.shutDown()
    }

    @Test func aFailingModelSaysSo() async throws {
        let bench = try StemBench(model: FakeStemModel(fails: true))
        let log = Self.request(bench, audio: StemBench.audio())
        await bench.service.settle()
        #expect(log.statuses.last == .failed("Não consegui separar esta faixa."))
        #expect(log.results.isEmpty)
        // O serviço continua de pé para a próxima faixa.
        let again = Self.request(bench, audio: StemBench.audio())
        await bench.service.settle()
        #expect(again.statuses.last == .failed("Não consegui separar esta faixa."))
        bench.service.shutDown()
    }

    @Test func aSilentTrackIsReadyWithoutTheModel() async throws {
        let bench = try StemBench()
        let silence = DeckAudio(left: [Float](repeating: 0, count: 10_000), right: [Float](repeating: 0, count: 10_000))
        let log = Self.request(bench, audio: silence)
        await bench.service.settle()
        #expect(log.statuses.last == .ready)
        #expect(bench.model.calls == 0)
        bench.service.shutDown()
    }

    @Test func shutDownDeletesTheFolder() async throws {
        let bench = try StemBench()
        _ = Self.request(bench, audio: StemBench.audio(), key: "k")
        await bench.service.settle()
        #expect(FileManager.default.fileExists(atPath: bench.cache.folder.path))
        bench.service.shutDown()
        #expect(!FileManager.default.fileExists(atPath: bench.cache.folder.path))
        // Depois de encerrado, um pedido não faz nada.
        let late = Self.request(bench, audio: StemBench.audio())
        await bench.service.settle()
        #expect(late.results.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: bench.cache.folder.path))
    }
}
