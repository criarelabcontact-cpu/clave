import ClaveLanguage
import ClaveStems
import Foundation

/// O estado dos stems de um deck, para a tela.
enum StemStatus: Equatable {
    /// Deck sem faixa.
    case none
    /// Com faixa, e os stems ainda não foram pedidos (a separação automática está desligada).
    case idle
    /// Não há como separar: falta o modelo, ou ele não abriu. A frase diz qual dos dois.
    case unavailable(String)
    /// Na fila: esperando a vez, ou o dono parar de trocar de faixa.
    case waiting
    /// Separando; de 0 a 1.
    case separating(Double)
    case ready
    case failed(String)
}

/// Faz os stems das faixas dos decks fora da linha principal, uma faixa por vez, guardando o resultado na
/// pasta temporária para não refazer a conta quando a mesma faixa volta.
@MainActor
final class StemService {
    /// Carrega o modelo.
    typealias Loader = @Sendable () async throws -> StemModel

    static var missingText: String { L("O separador de stems não está instalado.") }
    static var brokenText: String { L("O separador de stems não abriu neste Mac.") }
    static var failedText: String { L("Não consegui separar esta faixa.") }

    /// Um pedido. A linha que separa consulta `isCancelled` a cada trecho.
    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        /// Só na linha principal: o pedido já entregou o resultado (ou desistiu) e não muda mais o estado.
        var isClosed = false

        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
    }

    /// O modelo, para poder ir até a linha que separa. Só um pedido roda por vez, então só uma linha o usa.
    private final class ModelBox: @unchecked Sendable {
        let model: StemModel
        init(_ model: StemModel) { self.model = model }
    }

    let cache: StemCache
    private let delay: Duration
    private let idleRelease: Duration
    private let loader: Loader
    private var jobs: [Int: Job] = [:]
    private var tasks: [Task<Void, Never>] = []
    /// O último pedido da fila: o próximo espera por ele.
    private var tail: Task<Void, Never>?
    private var model: ModelBox?
    private var releaseTask: Task<Void, Never>?
    private var isShutDown = false

    /// `true` enquanto o modelo está na memória (ele sai sozinho depois de um tempo sem pedidos).
    var hasLoadedModel: Bool { model != nil }

    /// `delay` = quanto a faixa tem de ficar no deck antes de a separação começar (quem passa pelas ideias
    /// depressa não dispara uma separação por faixa). `idleRelease` = quanto tempo sem pedidos até o modelo
    /// sair da memória (ele ocupa cerca de 2 GB enquanto trabalha).
    init(cache: StemCache, delay: Duration = .milliseconds(1_500), idleRelease: Duration = .seconds(20), model loader: @escaping Loader) {
        self.cache = cache
        self.delay = delay
        self.idleRelease = idleRelease
        self.loader = loader
    }

    /// Pede os stems de uma faixa. `id` identifica quem pede (o deck): um pedido novo com o mesmo `id`
    /// cancela o anterior. `update` recebe cada mudança de estado e `done`, os stems prontos; nenhum dos
    /// dois é chamado depois de o pedido ser cancelado.
    func request(
        id: Int, audio: DeckAudio, key: String?,
        update: @escaping @MainActor (StemStatus) -> Void, done: @escaping @MainActor (StemSet) -> Void
    ) {
        cancel(id: id)
        guard !isShutDown else { return }
        let job = Job()
        jobs[id] = job
        update(.waiting)
        let previous = tail
        let task = Task { [weak self, delay, cache] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            var delivered = false
            if !job.isCancelled, let key {
                let stored = await Task.detached(priority: .userInitiated) { cache.load(key: key, frames: audio.frames) }.value
                if let stored {
                    // Já separada nesta abertura do app: entrega na hora, sem esperar a vez.
                    self?.finish(id, job, stored, update, done)
                    delivered = true
                }
            }
            // Um de cada vez, sempre. Mesmo o pedido que sai cedo (cancelado, ou atendido pela pasta
            // temporária) só libera a fila quando o anterior terminar: senão, quem vem depois dele começaria
            // com o anterior ainda no modelo, e duas faixas no modelo ao mesmo tempo dobram a memória e
            // podem misturar o som de uma nos stems da outra.
            await previous?.value
            guard let self else { return }
            if !delivered, !job.isCancelled {
                await self.run(id, job, audio, key, update, done)
            }
            // Qualquer que tenha sido a saída, o relógio que tira o modelo da memória é remarcado.
            self.scheduleRelease()
        }
        tail = task
        tasks.append(task)
    }

    func cancel(id: Int) {
        guard let job = jobs.removeValue(forKey: id) else { return }
        job.cancel()
        job.isClosed = true
    }

    private func finish(
        _ id: Int, _ job: Job, _ stems: StemSet,
        _ update: @MainActor (StemStatus) -> Void, _ done: @MainActor (StemSet) -> Void
    ) {
        guard !job.isCancelled, !job.isClosed, jobs[id] === job else { return }
        job.isClosed = true
        jobs[id] = nil
        update(.ready)
        done(stems)
    }

    private func close(_ id: Int, _ job: Job, _ status: StemStatus, _ update: @MainActor (StemStatus) -> Void) {
        guard !job.isCancelled, !job.isClosed, jobs[id] === job else { return }
        job.isClosed = true
        jobs[id] = nil
        update(status)
    }

    private func run(
        _ id: Int, _ job: Job, _ audio: DeckAudio, _ key: String?,
        _ update: @escaping @MainActor (StemStatus) -> Void, _ done: @escaping @MainActor (StemSet) -> Void
    ) async {
        releaseTask?.cancel()
        if model == nil {
            do {
                model = ModelBox(try await loader())
            } catch CoreMLStemModel.Failure.missing {
                close(id, job, .unavailable(Self.missingText), update)
                return
            } catch {
                close(id, job, .unavailable(Self.brokenText), update)
                return
            }
        }
        guard let box = model, !job.isCancelled, !job.isClosed else { return }
        update(.separating(0))
        // Com o app em segundo plano o macOS reduz o ritmo dele (App Nap), e a separação levava o dobro do
        // tempo (medido em 19/12/2026: 75 s em vez de 35 s). Durante a conta, o app pede para não ser freado.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: L("Separando os stems de uma faixa"))
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let result: Result<StemSet, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try StemSeparator.separate(
                    left: audio.left, right: audio.right, frames: audio.frames, model: box.model,
                    progress: { value in
                        Task { @MainActor in
                            // O aviso de progresso pode chegar depois do "pronto": aí não vale mais.
                            if !job.isCancelled, !job.isClosed { update(.separating(value)) }
                        }
                    },
                    isCancelled: { job.isCancelled }))
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let stems):
            guard !job.isCancelled else { return }
            if let key {
                // Guardar leva um instante (são quase 200 MB numa faixa de 6 minutos): não segura a entrega.
                let cache = cache
                tasks.append(Task.detached(priority: .utility) { cache.store(stems, key: key) })
            }
            finish(id, job, stems, update, done)
        case .failure:
            close(id, job, .failed(Self.failedText), update)
        }
    }

    /// Sem pedidos por um tempo, o modelo sai da memória (são cerca de 2 GB); volta em cerca de 1 s quando
    /// for preciso. Chamado no fim de todo pedido; com outro pedido ainda em andamento, é ele quem remarca.
    private func scheduleRelease() {
        releaseTask?.cancel()
        guard !isShutDown, model != nil else { return }
        releaseTask = Task { [weak self, idleRelease] in
            try? await Task.sleep(for: idleRelease)
            guard !Task.isCancelled, let self, self.jobs.isEmpty else { return }
            self.model = nil
        }
    }

    /// Espera tudo o que está em andamento terminar (para os testes).
    func settle() async {
        for _ in 0..<200 {
            let pending = tasks
            tasks.removeAll()
            guard !pending.isEmpty else { return }
            for task in pending { await task.value }
            await Task.yield()
        }
    }

    /// O app está fechando: cancela tudo e apaga a pasta temporária.
    func shutDown() {
        isShutDown = true
        for id in Array(jobs.keys) { cancel(id: id) }
        releaseTask?.cancel()
        releaseTask = nil
        model = nil
        cache.removeAll()
    }
}
