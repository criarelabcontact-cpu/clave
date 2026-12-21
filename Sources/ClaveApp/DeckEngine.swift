import AVFoundation
import ClaveEngine
import ClaveStems
import Observation
import os

/// Os dois decks da aba Decks.
enum DeckID: Int, CaseIterable, Sendable {
    case a, b

    var other: DeckID { self == .a ? .b : .a }
    var letter: String { self == .a ? "A" : "B" }
}

/// Para onde vai o som dos decks.
enum DeckOutput {
    /// A saída de som do Mac.
    case speaker
    /// Renderização manual sem relógio de tempo real: testes e exportação.
    case offline
    /// O mesmo caminho da saída de som (renderização manual em modo de tempo real, pela ponte), mas sem o
    /// motor de saída: quem pede o som é o teste.
    case manual
}

enum DeckEngineError: Error, Equatable {
    /// `renderOffline` só existe no motor criado com `offline: true`.
    case notOffline
    case renderFailed
}

/// Um pedido para a linha de áudio. Só valores simples: ela copia sem alocar memória.
struct DeckCommand {
    var serial = 0
    var setsAudio = false
    var left: UnsafeMutablePointer<Float>?
    var right: UnsafeMutablePointer<Float>?
    var frames = 0
    var setsFrame = false
    var frame = 0
    var setsPlaying = false
    var playing = false
    var setsLoop = false
    var loopStart = -1
    var loopEnd = -1
    var setsRate = false
    var rate = 1.0
    /// Com `setsFrame`: o ponto pedido vale para quando o outro deck estiver em `linkReference`; se ele já
    /// tiver andado, este anda junto, `linkRatio` quadros para cada quadro do outro.
    var linked = false
    var linkReference = 0
    var linkRatio = 1.0
    /// Os stems da faixa: voz, baixo e bateria, cada um com seus dois canais. Tudo `nil` tira os stems.
    var setsStems = false
    var stemFrames = 0
    var voiceLeft: UnsafeMutablePointer<Int16>?
    var voiceRight: UnsafeMutablePointer<Int16>?
    var bassLeft: UnsafeMutablePointer<Int16>?
    var bassRight: UnsafeMutablePointer<Int16>?
    var drumsLeft: UnsafeMutablePointer<Int16>?
    var drumsRight: UnsafeMutablePointer<Int16>?
    /// O nível de cada parte, de 0 a 1.
    var setsStemGains = false
    var gainVoice: Float = 1
    var gainMelody: Float = 1
    var gainBass: Float = 1
    var gainDrums: Float = 1

    var isEmpty: Bool { !(setsAudio || setsFrame || setsPlaying || setsLoop || setsRate || setsStems || setsStemGains) }

    /// Junta um pedido mais novo a este: o que o mais novo define vence.
    mutating func merge(_ newer: DeckCommand) {
        serial = max(serial, newer.serial)
        if newer.setsAudio {
            setsAudio = true
            left = newer.left
            right = newer.right
            frames = newer.frames
        }
        if newer.setsFrame {
            setsFrame = true
            frame = newer.frame
            linked = newer.linked
            linkReference = newer.linkReference
            linkRatio = newer.linkRatio
        }
        if newer.setsPlaying {
            setsPlaying = true
            playing = newer.playing
        }
        if newer.setsLoop {
            setsLoop = true
            loopStart = newer.loopStart
            loopEnd = newer.loopEnd
        }
        if newer.setsRate {
            setsRate = true
            rate = newer.rate
        }
        if newer.setsStems {
            setsStems = true
            stemFrames = newer.stemFrames
            voiceLeft = newer.voiceLeft
            voiceRight = newer.voiceRight
            bassLeft = newer.bassLeft
            bassRight = newer.bassRight
            drumsLeft = newer.drumsLeft
            drumsRight = newer.drumsRight
        }
        if newer.setsStemGains {
            setsStemGains = true
            gainVoice = newer.gainVoice
            gainMelody = newer.gainMelody
            gainBass = newer.gainBass
            gainDrums = newer.gainDrums
        }
    }
}

/// A parte de um deck que vive na linha de áudio: de onde ler, se está tocando, o trecho em loop
/// e o ajuste fino que mantém o andamento exato.
///
/// O `AVAudioUnitTimePitch` arredonda o andamento pedido para um número inteiro de quadros a cada 512 de
/// saída, e o andamento real fica até 0,1 % fora do pedido (medido em 18/12/2026). Sozinho, isso faria duas
/// faixas casadas se afastarem cerca de 1 ms por segundo. Por isso o deck mede quantos quadros são puxados
/// para cada quadro que sai e lê a faixa um pouquinho mais depressa ou mais devagar (`step`), de modo que a
/// música avance exatamente `rate` por quadro de saída. A diferença de tom desse ajuste é de até 2 centésimos
/// de semitom. A conta só fecha com ciclos de 512 quadros: é por isso que os decks rodam num motor próprio,
/// de ciclo fixo (ver `DeckBridge`).
final class DeckCore: @unchecked Sendable {
    /// Quanto do erro de posição é corrigido a cada quadro lido (corrige em cerca de 0,7 s).
    static let correctionGain = 1.0 / 32_768
    /// Ciclo em que a entrada puxada foge mais que isto do andamento pedido não conta (é a unidade se abastecendo).
    static let outlierTolerance = 0.02

    // Estado da linha de áudio. Com o motor parado, a linha principal pode mexer aqui direto.
    private var left: UnsafeMutablePointer<Float>?
    private var right: UnsafeMutablePointer<Float>?
    private var frames = 0
    /// Posição de leitura, em quadros; fracionária quando o ajuste fino está agindo.
    private var position = 0.0
    private var playing = false
    private var loopStart = -1
    private var loopEnd = -1
    private var appliedSerial = 0
    /// O andamento pedido: quanto a música deve avançar para cada quadro de saída.
    private var rate = 1.0
    /// Quantos quadros de entrada a unidade de andamento puxa, em média, para cada quadro de saída.
    private var pullRatio = 1.0
    /// Quanto a posição avança a cada quadro lido.
    private var step = 1.0
    private var seenCycle = -1
    private var cycleLength = 0
    private var pulledInCycle = 0
    /// O ponto a partir do qual o avanço da música é comparado com o relógio de saída.
    private var anchorOutput = 0
    private var advanced = 0.0
    private var needsAnchor = true
    /// Onde a leitura estava no começo do ciclo atual (para o outro deck se casar com este).
    private var positionAtCycleStart = 0.0
    // Os stems da faixa (voz, baixo e bateria; a melodia é a faixa menos os três) e o nível de cada parte.
    private var voiceLeft: UnsafeMutablePointer<Int16>?
    private var voiceRight: UnsafeMutablePointer<Int16>?
    private var bassLeft: UnsafeMutablePointer<Int16>?
    private var bassRight: UnsafeMutablePointer<Int16>?
    private var drumsLeft: UnsafeMutablePointer<Int16>?
    private var drumsRight: UnsafeMutablePointer<Int16>?
    private var hasStems = false
    /// Os níveis pedidos (voz, melodia, baixo, bateria) e os que estão valendo: estes caminham até aqueles
    /// em cerca de 15 ms, para a mudança não estalar.
    private var gainTarget: (Float, Float, Float, Float) = (1, 1, 1, 1)
    private var gainNow: (Float, Float, Float, Float) = (1, 1, 1, 1)
    /// Quanto do caminho até o nível pedido é andado a cada quadro.
    static let gainGlide: Float = 0.005
    /// 1 dividido pelo valor de 16 bits que corresponde a 1,0.
    private static let stemUnit: Float = 1 / StemSet.scale
    /// Pedidos que o relógio já passou adiante e o deck ainda não aplicou.
    var inbox = DeckCommand()
    /// O que a interface lê sem trava: posição em quadros, tocando (0 ou 1) e o último pedido aplicado.
    private let published = UnsafeMutablePointer<Int64>.allocate(capacity: 3)

    init() {
        published.initialize(repeating: 0, count: 3)
    }

    deinit {
        published.deallocate()
    }

    var publishedFrame: Int { Int(published[0]) }
    var publishedPlaying: Bool { published[1] != 0 }
    var publishedSerial: Int { Int(published[2]) }

    /// Onde a leitura deste deck estava no começo do ciclo `cycle`.
    func position(atStartOf cycle: Int) -> Double {
        seenCycle == cycle ? positionAtCycleStart : position
    }

    /// `other` é o outro deck, para os pedidos que casam este com ele.
    func apply(_ command: DeckCommand, other: DeckCore? = nil, cycle: Int = -1) {
        let wasPlaying = playing
        if command.setsAudio {
            left = command.left
            right = command.right
            frames = command.left == nil ? 0 : command.frames
        }
        if command.setsFrame {
            position = Double(command.frame)
            if command.linked, let other {
                position += (other.position(atStartOf: cycle) - Double(command.linkReference)) * command.linkRatio
            }
        }
        if command.setsPlaying { playing = command.playing }
        if command.setsLoop {
            loopStart = command.loopStart
            loopEnd = command.loopEnd
        }
        if command.setsRate, command.rate.isFinite, command.rate > 0 {
            rate = command.rate
            // O palpite inicial é o arredondamento que a unidade faz; a medição a cada ciclo confirma ou corrige.
            pullRatio = (command.rate * Double(DeckBridge.blockSize)).rounded() / Double(DeckBridge.blockSize)
        }
        if command.setsStems {
            voiceLeft = command.voiceLeft
            voiceRight = command.voiceRight
            bassLeft = command.bassLeft
            bassRight = command.bassRight
            drumsLeft = command.drumsLeft
            drumsRight = command.drumsRight
            // Stems de outro tamanho nunca são lidos: seriam de outra faixa.
            hasStems = command.stemFrames == frames && frames > 0 && voiceLeft != nil && voiceRight != nil
                && bassLeft != nil && bassRight != nil && drumsLeft != nil && drumsRight != nil
        } else if command.setsAudio {
            hasStems = false
        }
        if command.setsStemGains {
            gainTarget = (command.gainVoice, command.gainMelody, command.gainBass, command.gainDrums)
        }
        position = max(0, min(Double(frames), position))
        // Loop ligado com a leitura já além do fim do trecho: entra no trecho mantendo a batida.
        if loopEnd > loopStart, position >= Double(loopEnd) {
            let length = Double(loopEnd - loopStart)
            position = Double(loopStart) + (position - Double(loopStart)).truncatingRemainder(dividingBy: length)
        }
        if left == nil { playing = false }
        if !hasStems {
            // Sem stems o que se ouve é a faixa inteira: quando eles chegarem, os níveis partem daí.
            gainNow = (1, 1, 1, 1)
        } else if !wasPlaying {
            // Parado, não há som para estalar: os níveis novos valem na hora.
            gainNow = gainTarget
        }
        // Só o que mexe na posição ou no andamento refaz a conta do ajuste fino; trocar stems e níveis, não.
        if command.setsAudio || command.setsFrame || command.setsPlaying || command.setsLoop || command.setsRate {
            needsAnchor = true
        }
        appliedSerial = max(appliedSerial, command.serial)
        publish()
    }

    /// `true` quando alguma parte está fora do nível cheio: aí o som é montado quadro a quadro.
    private var isMixingStems: Bool {
        hasStems && (gainNow != (1, 1, 1, 1) || gainTarget != (1, 1, 1, 1))
    }

    /// Um passo dos níveis em direção ao pedido.
    @inline(__always)
    private func glideGains() {
        gainNow.0 += (gainTarget.0 - gainNow.0) * Self.gainGlide
        gainNow.1 += (gainTarget.1 - gainNow.1) * Self.gainGlide
        gainNow.2 += (gainTarget.2 - gainNow.2) * Self.gainGlide
        gainNow.3 += (gainTarget.3 - gainNow.3) * Self.gainGlide
    }

    /// Chegando perto o bastante, os níveis assentam no pedido (e, com tudo em 1, a cópia direta volta a valer).
    private func settleGains() {
        let near: Float = 1e-4
        if abs(gainTarget.0 - gainNow.0) < near, abs(gainTarget.1 - gainNow.1) < near,
           abs(gainTarget.2 - gainNow.2) < near, abs(gainTarget.3 - gainNow.3) < near {
            gainNow = gainTarget
        }
    }

    /// O quadro `index` de um canal com cada parte no seu nível: a faixa no nível da melodia, e voz, baixo e
    /// bateria com a diferença entre o nível deles e o dela.
    @inline(__always)
    private func mixed(
        _ mix: UnsafeMutablePointer<Float>, _ voice: UnsafeMutablePointer<Int16>, _ bass: UnsafeMutablePointer<Int16>,
        _ drums: UnsafeMutablePointer<Int16>, _ index: Int
    ) -> Float {
        mix[index] * gainNow.1 + Self.stemUnit * (
            (gainNow.0 - gainNow.1) * Float(voice[index]) + (gainNow.2 - gainNow.1) * Float(bass[index])
                + (gainNow.3 - gainNow.1) * Float(drums[index]))
    }

    private func publish() {
        published[0] = Int64(position)
        published[1] = playing ? 1 : 0
        published[2] = Int64(appliedSerial)
    }

    /// Começo de um ciclo de áudio (na primeira vez em que o deck é puxado nele): fecha a conta do ciclo
    /// anterior, aplica os pedidos e escolhe o passo de leitura deste ciclo.
    private func beginCycle(_ transport: DeckTransport) {
        if cycleLength > 0 {
            let pulled = Double(pulledInCycle) / Double(cycleLength)
            if abs(pulled / rate - 1) < Self.outlierTolerance {
                pullRatio += 0.05 * (pulled - pullRatio)
            } else {
                // A unidade se abasteceu além da conta (acontece ao ligar): não é a música que correu.
                needsAnchor = true
            }
        }
        cycleLength = transport.cycleLength
        pulledInCycle = 0
        if inbox.serial > appliedSerial {
            apply(inbox, other: transport.other(self), cycle: transport.cycleIndex)
            inbox = DeckCommand()
            inbox.serial = appliedSerial
        }
        seenCycle = transport.cycleIndex
        positionAtCycleStart = position
        if needsAnchor || !playing {
            anchorOutput = transport.cycleStart
            advanced = 0
            needsAnchor = false
        }
        let base = rate / pullRatio
        let error = advanced - rate * Double(transport.cycleStart - anchorOutput)
        step = max(base * 0.995, min(base * 1.005, base - Self.correctionGain * error))
    }

    /// Preenche a saída com o próximo pedaço da faixa. Devolve `true` se só saiu silêncio.
    func render(frameCount: Int, buffers: UnsafeMutableAudioBufferListPointer, transport: DeckTransport) -> Bool {
        if transport.cycleIndex != seenCycle { beginCycle(transport) }
        pulledInCycle += frameCount
        guard buffers.count > 0, let firstData = buffers[0].mData else { return true }
        let outLeft = firstData.assumingMemoryBound(to: Float.self)
        let outRight = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil

        var written = 0
        if playing, let left, let right, frames > 0 {
            let looping = loopEnd > loopStart
            let loopLength = looping ? loopEnd - loopStart : 0
            let last = frames - 1
            let mixing = isMixingStems
            while written < frameCount {
                if position >= Double(frames) {
                    // Fim da faixa: o deck para sozinho.
                    playing = false
                    position = Double(frames)
                    break
                }
                let index = Int(position)
                if step == 1, position == Double(index) {
                    // Andamento exato sem ajuste: copia os quadros como estão.
                    let limit = looping && index < loopEnd ? loopEnd : frames
                    let count = min(limit - index, frameCount - written)
                    if mixing, let voiceLeft, let voiceRight, let bassLeft, let bassRight, let drumsLeft, let drumsRight {
                        for offset in 0..<count {
                            outLeft[written + offset] = mixed(left, voiceLeft, bassLeft, drumsLeft, index + offset)
                            outRight?[written + offset] = mixed(right, voiceRight, bassRight, drumsRight, index + offset)
                            glideGains()
                        }
                    } else {
                        (outLeft + written).update(from: left + index, count: count)
                        outRight.map { ($0 + written).update(from: right + index, count: count) }
                    }
                    written += count
                    position += Double(count)
                    advanced += Double(count)
                    if looping, position >= Double(loopEnd), index < loopEnd { position -= Double(loopLength) }
                } else {
                    // Entre dois quadros: curva suave pelos quatro vizinhos.
                    let t = Float(position - Double(index))
                    var i2 = index + 1, i3 = index + 2
                    if looping, index < loopEnd {
                        if i2 >= loopEnd { i2 -= loopLength }
                        if i3 >= loopEnd { i3 -= loopLength }
                    }
                    let i0 = max(0, index - 1)
                    i2 = min(last, i2)
                    i3 = min(last, i3)
                    if mixing, let voiceLeft, let voiceRight, let bassLeft, let bassRight, let drumsLeft, let drumsRight {
                        outLeft[written] = Self.curve(
                            mixed(left, voiceLeft, bassLeft, drumsLeft, i0), mixed(left, voiceLeft, bassLeft, drumsLeft, index),
                            mixed(left, voiceLeft, bassLeft, drumsLeft, i2), mixed(left, voiceLeft, bassLeft, drumsLeft, i3), t)
                        outRight?[written] = Self.curve(
                            mixed(right, voiceRight, bassRight, drumsRight, i0), mixed(right, voiceRight, bassRight, drumsRight, index),
                            mixed(right, voiceRight, bassRight, drumsRight, i2), mixed(right, voiceRight, bassRight, drumsRight, i3), t)
                        glideGains()
                    } else {
                        outLeft[written] = Self.curve(left[i0], left[index], left[i2], left[i3], t)
                        outRight?[written] = Self.curve(right[i0], right[index], right[i2], right[i3], t)
                    }
                    written += 1
                    position += step
                    advanced += step
                    if looping, position >= Double(loopEnd), index < loopEnd { position -= Double(loopLength) }
                }
            }
            if mixing { settleGains() }
        }
        if written < frameCount {
            (outLeft + written).update(repeating: 0, count: frameCount - written)
            outRight.map { ($0 + written).update(repeating: 0, count: frameCount - written) }
        }
        publish()
        return written == 0
    }

    /// Curva de Catmull-Rom: passa pelos quadros `p1` (t = 0) e `p2` (t = 1).
    @inline(__always)
    private static func curve(_ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float, _ t: Float) -> Float {
        p1 + 0.5 * t * (p2 - p0 + t * (2 * p0 - 5 * p1 + 4 * p2 - p3 + t * (3 * (p1 - p2) + p3 - p0)))
    }
}

/// Leva os pedidos da interface para os dois decks. O relógio passa os pedidos adiante no começo de cada
/// ciclo de áudio, e assim os dois decks recebem o mesmo lote no mesmo ciclo: é o que os faz começar juntos.
final class DeckTransport: @unchecked Sendable {
    let cores = [DeckCore(), DeckCore()]
    private let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    // Sob a trava.
    private var pendingA = DeckCommand()
    private var pendingB = DeckCommand()
    private var hasPending = false
    // Relógio de saída, escrito só pela linha de áudio: o ciclo atual, onde ele começa e quantos quadros tem.
    private(set) var cycleIndex = 0
    private(set) var cycleStart = 0
    private(set) var cycleLength = 0

    init() {
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        lock.deallocate()
    }

    /// Linha principal, com o motor rodando: deixa os pedidos para o próximo ciclo.
    func post(a: DeckCommand?, b: DeckCommand?) {
        os_unfair_lock_lock(lock)
        if let a { pendingA.merge(a) }
        if let b { pendingB.merge(b) }
        hasPending = true
        os_unfair_lock_unlock(lock)
    }

    /// Linha de áudio: o relógio avisa que um ciclo de `frames` quadros de saída está começando.
    func beginCycle(frames: Int) {
        latch()
        cycleStart += cycleLength
        cycleLength = frames
        cycleIndex += 1
    }

    /// Linha de áudio, começo do ciclo. Só tenta a trava: se a interface estiver escrevendo, fica para o próximo ciclo.
    func latch() {
        guard os_unfair_lock_trylock(lock) else { return }
        if hasPending {
            if !pendingA.isEmpty { cores[0].inbox.merge(pendingA) }
            if !pendingB.isEmpty { cores[1].inbox.merge(pendingB) }
            pendingA = DeckCommand()
            pendingB = DeckCommand()
            hasPending = false
        }
        os_unfair_lock_unlock(lock)
    }

    /// Linha principal, com o motor parado: aplica na hora o que foi pedido e o que ainda estava na fila.
    func applyNow(a: DeckCommand?, b: DeckCommand?) {
        post(a: a, b: b)
        latch()
        for core in cores where !core.inbox.isEmpty {
            core.apply(core.inbox, other: other(core))
            core.inbox = DeckCommand()
        }
    }

    func other(_ core: DeckCore) -> DeckCore {
        core === cores[0] ? cores[1] : cores[0]
    }
}

/// Entrega o som dos decks à saída de som do Mac em pedaços do tamanho que ela pedir, produzindo-o sempre em
/// ciclos de 512 quadros. A unidade de andamento do sistema só se comporta de modo previsível com ciclos
/// desse tamanho, e a saída de som de verdade pede tamanhos variados (470, 471, 1 024…).
final class DeckBridge: @unchecked Sendable {
    static let blockSize = 512

    /// Produz o próximo ciclo de 512 quadros nos dois canais. `false` = não deu; o ciclo sai em silêncio.
    private let produce: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Bool
    private let left = UnsafeMutablePointer<Float>.allocate(capacity: blockSize)
    private let right = UnsafeMutablePointer<Float>.allocate(capacity: blockSize)
    /// Quadros já produzidos e ainda não entregues (ficam no fim dos dois vetores).
    private var available = 0

    init(produce: @escaping (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Bool) {
        self.produce = produce
        left.initialize(repeating: 0, count: Self.blockSize)
        right.initialize(repeating: 0, count: Self.blockSize)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    /// Chamado pela linha de áudio. Não aloca memória.
    func pull(frames: Int, left outLeft: UnsafeMutablePointer<Float>, right outRight: UnsafeMutablePointer<Float>?) {
        var written = 0
        while written < frames {
            if available == 0 {
                if !produce(left, right) {
                    left.update(repeating: 0, count: Self.blockSize)
                    right.update(repeating: 0, count: Self.blockSize)
                }
                available = Self.blockSize
            }
            let count = min(available, frames - written)
            let offset = Self.blockSize - available
            (outLeft + written).update(from: left + offset, count: count)
            outRight.map { ($0 + written).update(from: right + offset, count: count) }
            written += count
            available -= count
        }
    }

    /// A ponte que toca o motor dos decks (em renderização manual, modo tempo real).
    static func live(_ render: @escaping AVAudioEngineManualRenderingBlock) -> DeckBridge {
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        let bytes = UInt32(blockSize * MemoryLayout<Float>.size)
        return DeckBridge { left, right in
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: left)
            list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: right)
            var status: OSStatus = noErr
            return render(AVAudioFrameCount(blockSize), list.unsafeMutablePointer, &status) == .success
        }
    }
}

/// O som dos dois decks: cada um com andamento, tom, volume e loop próprios, saindo juntos pelo crossfader.
///
/// Os decks vivem num motor em renderização manual, sempre em ciclos de 512 quadros. Para tocar, um segundo
/// motor (`output`) leva esse som à saída do Mac por uma `DeckBridge`. Com `offline: true` não há segundo
/// motor: o som é pedido por `renderOffline` (testes e exportação).
@MainActor
@Observable
final class DeckEngine {
    private struct Shadow: Equatable {
        var frames = 0
        /// Onde a leitura está (um pouco à frente do que se ouve, enquanto toca).
        var frame = 0
        var playing = false
        var loop: ClosedRange<Double>?
        /// De onde o deck começou a tocar da última vez.
        var anchor = 0
    }

    /// O som sai cerca de 80 ms depois de lido: é o tempo que a unidade de andamento segura. Medido em
    /// 18/12/2026: 7 ciclos de 512 quadros com o andamento original, e até 100 quadros a mais ou a menos com ele mudado.
    static let latencyFrames = 3_584.0

    /// O que a tela mostra de cada deck. Segue a linha de áudio, e se adianta a ela quando um pedido acabou de sair.
    private var shadows = [Shadow(), Shadow()]
    private var volumes = [1.0, 1.0]
    private var rates = [1.0, 1.0]
    private var storedCrossfader = 0.5
    private var storedMasterVolume = 0.8

    let mode: DeckOutput
    /// `true` quando o som não vai para o alto-falante: é pedido por `renderOffline`.
    var isOffline: Bool { mode != .speaker }
    /// O motor dos decks (renderização manual, ciclos de 512 quadros).
    @ObservationIgnored private let engine = AVAudioEngine()
    /// O motor que leva o som à saída do Mac. Não existe no modo offline.
    @ObservationIgnored private var output: AVAudioEngine?
    /// Fora do alto-falante, entrega o som no tamanho pedido sem perder o resto de cada ciclo de 512.
    @ObservationIgnored private var offlineBridge: DeckBridge?
    @ObservationIgnored private var outputObserver: NSObjectProtocol?
    @ObservationIgnored private let transport = DeckTransport()
    @ObservationIgnored private let pitches = [AVAudioUnitTimePitch(), AVAudioUnitTimePitch()]
    @ObservationIgnored private let mixers = [AVAudioMixerNode(), AVAudioMixerNode()]
    @ObservationIgnored private var audios: [DeckAudio?] = [nil, nil]
    @ObservationIgnored private var stemSets: [StemSet?] = [nil, nil]
    /// O nível de cada parte (voz, melodia, baixo, bateria) de cada deck.
    private var stemLevels = [[1.0, 1.0, 1.0, 1.0], [1.0, 1.0, 1.0, 1.0]]
    /// Stems trocados que a linha de áudio ainda pode estar lendo; soltos quando ela confirma o pedido da troca.
    @ObservationIgnored private var retiredStems: [(deck: Int, serial: Int, stems: StemSet)] = []
    /// Áudios trocados que a linha de áudio ainda pode estar lendo; soltos quando ela confirma o pedido da troca.
    @ObservationIgnored private var retired: [(deck: Int, serial: Int, audio: DeckAudio)] = []
    @ObservationIgnored private var lastPosted = [0, 0]
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var idleSince: Date?

    /// `offline: true` monta o motor em renderização manual: nada vai para o alto-falante, e o som sai por `renderOffline`.
    convenience init(offline: Bool = false) {
        self.init(output: offline ? .offline : .speaker)
    }

    init(output mode: DeckOutput) {
        self.mode = mode
        let offline = mode == .offline
        let format = AVAudioFormat(standardFormatWithSampleRate: DeckAudio.sampleRate, channels: 2)!
        // O relógio entra primeiro no mixer: é ele que o mixer puxa primeiro em cada ciclo.
        let clock = Self.makeClock(transport: transport, format: format)
        engine.attach(clock)
        engine.connect(clock, to: engine.mainMixerNode, format: format)
        for deck in DeckID.allCases {
            let source = Self.makeSource(core: transport.cores[deck.rawValue], transport: transport, format: format)
            engine.attach(source)
            engine.attach(pitches[deck.rawValue])
            engine.attach(mixers[deck.rawValue])
            engine.connect(source, to: pitches[deck.rawValue], format: format)
            engine.connect(pitches[deck.rawValue], to: mixers[deck.rawValue], format: format)
            engine.connect(mixers[deck.rawValue], to: engine.mainMixerNode, format: format)
        }
        applyGains()
        let block = AVAudioFrameCount(DeckBridge.blockSize)
        try? engine.enableManualRenderingMode(offline ? .offline : .realtime, format: format, maximumFrameCount: block)
        try? engine.start()
        // Alguns ciclos de silêncio logo de saída: a unidade de andamento se abastece agora, e não quando a
        // primeira faixa começar a tocar. Assim os dois decks atrasam igual desde o primeiro teste.
        let warmUp = DeckBridge.blockSize * 16
        var scratchLeft = [Float](repeating: 0, count: warmUp), scratchRight = scratchLeft
        if offline {
            offlineBridge = Self.makeOfflineBridge(engine)
            offlineBridge?.pull(frames: warmUp, left: &scratchLeft, right: &scratchRight)
        } else {
            let bridge = DeckBridge.live(engine.manualRenderingBlock)
            bridge.pull(frames: warmUp, left: &scratchLeft, right: &scratchRight)
            guard mode == .speaker else {
                // O caminho da saída de som, sem a saída: quem puxa a ponte é `renderOffline`.
                offlineBridge = bridge
                return
            }
            let speaker = AVAudioEngine()
            let node = Self.makeBridgeNode(bridge, format: format)
            speaker.attach(node)
            speaker.connect(node, to: speaker.mainMixerNode, format: format)
            output = speaker
            // Trocar de aparelho de som (ligar um fone, por exemplo) para a saída: religa se algo estava tocando.
            outputObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: speaker, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.outputChanged() }
            }
        }
    }

    private func outputChanged() {
        guard let output, !output.isRunning, shadows.contains(where: \.playing) else { return }
        _ = ensureRunning()
    }

    private nonisolated static func makeOfflineBridge(_ engine: AVAudioEngine) -> DeckBridge? {
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(DeckBridge.blockSize))
        else { return nil }
        return DeckBridge { left, right in
            guard (try? engine.renderOffline(buffer.frameCapacity, to: buffer)) == .success,
                  Int(buffer.frameLength) == DeckBridge.blockSize, let channels = buffer.floatChannelData else { return false }
            left.update(from: channels[0], count: DeckBridge.blockSize)
            right.update(from: channels[buffer.format.channelCount > 1 ? 1 : 0], count: DeckBridge.blockSize)
            return true
        }
    }

    private nonisolated static func makeBridgeNode(_ bridge: DeckBridge, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count > 0, let first = buffers[0].mData else { return noErr }
            bridge.pull(
                frames: Int(frameCount), left: first.assumingMemoryBound(to: Float.self),
                right: buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil)
            return noErr
        }
    }

    /// `true` enquanto a linha de áudio pode estar rodando (ou, no modo offline, sempre: lá tudo acontece nesta linha).
    private var isRendering: Bool { isOffline || (output?.isRunning ?? false) }

    private nonisolated static func makeClock(transport: DeckTransport, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frameCount, audioBufferList in
            transport.beginCycle(frames: Int(frameCount))
            for buffer in UnsafeMutableAudioBufferListPointer(audioBufferList) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            isSilence.pointee = true
            return noErr
        }
    }

    private nonisolated static func makeSource(core: DeckCore, transport: DeckTransport, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frameCount, audioBufferList in
            let silent = core.render(
                frameCount: Int(frameCount), buffers: UnsafeMutableAudioBufferListPointer(audioBufferList), transport: transport)
            isSilence.pointee = ObjCBool(silent)
            return noErr
        }
    }

    // MARK: - O que está em cada deck

    func audio(_ deck: DeckID) -> DeckAudio? { audios[deck.rawValue] }

    func duration(_ deck: DeckID) -> Double { Double(shadows[deck.rawValue].frames) / DeckAudio.sampleRate }

    /// O ponto da faixa que está saindo no alto-falante, em segundos. É o que a tela mostra e onde um cue novo cai.
    func time(_ deck: DeckID) -> Double {
        let shadow = shadows[deck.rawValue]
        guard shadow.playing else { return Double(shadow.frame) / DeckAudio.sampleRate }
        let held = Self.latencyFrames * rates[deck.rawValue]
        var heard = Double(shadow.frame) - held
        if let loop = shadow.loop {
            // Dentro de um loop, o que se ouve pode ser o fim do trecho enquanto a leitura já voltou ao começo.
            let start = loop.lowerBound * DeckAudio.sampleRate
            if Double(shadow.frame) >= start, heard < start { heard += (loop.upperBound - loop.lowerBound) * DeckAudio.sampleRate }
        } else if Double(shadow.frame) < Double(shadow.anchor) + 2 * held {
            // Logo depois de começar, ainda não saiu nada de antes do ponto de partida.
            heard = max(Double(shadow.anchor), heard)
        }
        return max(0, heard) / DeckAudio.sampleRate
    }

    /// Onde a leitura da faixa está, em segundos. Serve para casar um deck com o outro: os dois atrasam igual até o alto-falante.
    func inputTime(_ deck: DeckID) -> Double { Double(shadows[deck.rawValue].frame) / DeckAudio.sampleRate }

    func isPlaying(_ deck: DeckID) -> Bool { shadows[deck.rawValue].playing }

    func loop(_ deck: DeckID) -> ClosedRange<Double>? { shadows[deck.rawValue].loop }

    /// Põe uma faixa no deck, parada no começo. `nil` esvazia o deck.
    func install(_ audio: DeckAudio?, on deck: DeckID) {
        var command = DeckCommand()
        command.setsAudio = true
        command.left = audio?.left
        command.right = audio?.right
        command.frames = audio?.frames ?? 0
        command.setsFrame = true
        command.setsPlaying = true
        command.setsLoop = true
        // Faixa nova: os stems da anterior saem junto, e os níveis voltam ao cheio.
        command.setsStems = true
        command.setsStemGains = true
        let previousStems = stemSets[deck.rawValue]
        stemSets[deck.rawValue] = nil
        stemLevels[deck.rawValue] = [1, 1, 1, 1]
        let previous = audios[deck.rawValue]
        audios[deck.rawValue] = audio
        shadows[deck.rawValue] = Shadow(frames: audio?.frames ?? 0)
        // Com faixa nos dois decks os volumes deixam folga para a soma; com um só, ele toca inteiro.
        applyGains()
        // O andamento do deck vale para a faixa nova também.
        command.setsRate = true
        command.rate = rates[deck.rawValue]
        send([(deck, command)])
        if let previous, previous !== audio {
            // A linha de áudio pode estar no meio de um ciclo com o áudio antigo: ele fica vivo até ela confirmar a troca.
            retired.append((deck.rawValue, lastPosted[deck.rawValue], previous))
        }
        if let previousStems { retiredStems.append((deck.rawValue, lastPosted[deck.rawValue], previousStems)) }
        releaseRetired()
    }

    // MARK: - Stems

    func stems(_ deck: DeckID) -> StemSet? { stemSets[deck.rawValue] }

    /// Põe no deck os stems da faixa que está nele. `nil` tira. Recusa (`false`) se não forem do tamanho da
    /// faixa: seriam de outra.
    @discardableResult
    func setStems(_ stems: StemSet?, for deck: DeckID) -> Bool {
        let index = deck.rawValue
        if let stems {
            guard let audio = audios[index], stems.frames == audio.frames, stems.frames > 0 else { return false }
        }
        let previous = stemSets[index]
        guard previous !== stems else { return true }
        stemSets[index] = stems
        var command = DeckCommand()
        command.setsStems = true
        if let stems {
            command.stemFrames = stems.frames
            command.voiceLeft = stems.plane(.voice, channel: 0)
            command.voiceRight = stems.plane(.voice, channel: 1)
            command.bassLeft = stems.plane(.bass, channel: 0)
            command.bassRight = stems.plane(.bass, channel: 1)
            command.drumsLeft = stems.plane(.drums, channel: 0)
            command.drumsRight = stems.plane(.drums, channel: 1)
        }
        fillGains(&command, index)
        send([(deck, command)])
        if let previous { retiredStems.append((index, lastPosted[index], previous)) }
        releaseRetired()
        return true
    }

    /// O nível de cada parte, de 0 a 1, na ordem voz, melodia, baixo, bateria. Só muda o som com stems no deck.
    func setStemGains(_ gains: [Double], for deck: DeckID) {
        let index = deck.rawValue
        var levels = stemLevels[index]
        for (position, gain) in gains.prefix(4).enumerated() {
            levels[position] = gain.isFinite ? max(0, min(1, gain)) : 1
        }
        guard levels != stemLevels[index] else { return }
        stemLevels[index] = levels
        var command = DeckCommand()
        fillGains(&command, index)
        send([(deck, command)])
    }

    func stemGains(_ deck: DeckID) -> [Double] { stemLevels[deck.rawValue] }

    private func fillGains(_ command: inout DeckCommand, _ index: Int) {
        command.setsStemGains = true
        command.gainVoice = Float(stemLevels[index][StemKind.voice.rawValue])
        command.gainMelody = Float(stemLevels[index][StemKind.melody.rawValue])
        command.gainBass = Float(stemLevels[index][StemKind.bass.rawValue])
        command.gainDrums = Float(stemLevels[index][StemKind.drums.rawValue])
    }

    // MARK: - Tocar

    func play(_ deck: DeckID) {
        let shadow = shadows[deck.rawValue]
        guard shadow.frames > 0, !shadow.playing, ensureRunning() else { return }
        var command = DeckCommand()
        if shadow.frame >= shadow.frames {
            // No fim da faixa: recomeça do zero.
            command.setsFrame = true
            shadows[deck.rawValue].frame = 0
        }
        command.setsPlaying = true
        command.playing = true
        shadows[deck.rawValue].playing = true
        shadows[deck.rawValue].anchor = shadows[deck.rawValue].frame
        send([(deck, command)])
    }

    func pause(_ deck: DeckID) {
        guard shadows[deck.rawValue].playing else { return }
        refresh()
        var command = DeckCommand()
        command.setsPlaying = true
        shadows[deck.rawValue].playing = false
        send([(deck, command)])
    }

    func pauseAll() {
        refresh()
        var commands: [(DeckID, DeckCommand)] = []
        for deck in DeckID.allCases where shadows[deck.rawValue].playing {
            var command = DeckCommand()
            command.setsPlaying = true
            shadows[deck.rawValue].playing = false
            commands.append((deck, command))
        }
        if !commands.isEmpty { send(commands) }
    }

    func seek(_ deck: DeckID, to seconds: Double) {
        guard shadows[deck.rawValue].frames > 0 else { return }
        send([(deck, position(deck, seconds, playing: nil))])
    }

    /// Posiciona os decks dados e solta todos no mesmo ciclo de áudio. `nil` deixa o deck como está.
    func start(a: Double?, b: Double?) {
        var commands: [(DeckID, DeckCommand)] = []
        for (deck, seconds) in [(DeckID.a, a), (DeckID.b, b)] {
            guard let seconds, shadows[deck.rawValue].frames > 0 else { continue }
            commands.append((deck, position(deck, seconds, playing: true)))
        }
        guard !commands.isEmpty, ensureRunning() else { return }
        send(commands)
    }

    /// Põe o deck no ponto que corresponde a `seconds` quando o outro deck está em `otherSeconds`.
    /// Se o outro já tiver andado quando o pedido chegar à linha de áudio, este anda junto (`ratio` segundos
    /// para cada segundo do outro): é o que mantém as batidas juntas ao mexer num deck com o outro tocando.
    func seek(_ deck: DeckID, to seconds: Double, whenOtherAt otherSeconds: Double, ratio: Double, play: Bool) {
        guard shadows[deck.rawValue].frames > 0 else { return }
        var command = position(deck, seconds, playing: play ? true : nil)
        command.linked = true
        command.linkReference = Int((otherSeconds * DeckAudio.sampleRate).rounded())
        command.linkRatio = ratio.isFinite ? ratio : 1
        guard !play || ensureRunning() else { return }
        send([(deck, command)])
    }

    /// O pedido de ir a um ponto da faixa. Fora do trecho em loop, o loop é desligado.
    private func position(_ deck: DeckID, _ seconds: Double, playing: Bool?) -> DeckCommand {
        let index = deck.rawValue
        let frames = shadows[index].frames
        let target = seconds.isFinite ? max(0, min(frames, Int((seconds * DeckAudio.sampleRate).rounded()))) : 0
        var command = DeckCommand()
        command.setsFrame = true
        command.frame = target
        shadows[index].frame = target
        shadows[index].anchor = target
        if let loop = shadows[index].loop, !loop.contains(Double(target) / DeckAudio.sampleRate) {
            command.setsLoop = true
            shadows[index].loop = nil
        }
        if let playing {
            command.setsPlaying = true
            command.playing = playing
            shadows[index].playing = playing
        }
        return command
    }

    // MARK: - Andamento, tom, volumes, loop

    /// Quanto o deck acelera (acima de 1) ou freia, sem mudar o tom.
    func setRate(_ rate: Double, for deck: DeckID) {
        let value = rate.isFinite ? max(0.5, min(2, rate)) : 1
        guard value != rates[deck.rawValue] else { return }
        rates[deck.rawValue] = value
        pitches[deck.rawValue].rate = Float(value)
        var command = DeckCommand()
        command.setsRate = true
        command.rate = value
        send([(deck, command)])
    }

    func rate(_ deck: DeckID) -> Double { rates[deck.rawValue] }

    /// Sobe ou desce o tom do deck, em semitons, sem mudar o andamento.
    func setSemitones(_ semitones: Int, for deck: DeckID) {
        pitches[deck.rawValue].pitch = Float(max(-12, min(12, semitones)) * 100)
    }

    func setVolume(_ gain: Double, for deck: DeckID) {
        volumes[deck.rawValue] = gain.isFinite ? max(0, min(1, gain)) : 1
        applyGains()
    }

    func volume(_ deck: DeckID) -> Double { volumes[deck.rawValue] }

    /// 0 = só o deck A, 1 = só o deck B, no meio os dois com o mesmo peso.
    var crossfader: Double {
        get { storedCrossfader }
        set {
            storedCrossfader = newValue.isFinite ? max(0, min(1, newValue)) : 0.5
            applyGains()
        }
    }

    var masterVolume: Double {
        get { storedMasterVolume }
        set {
            storedMasterVolume = newValue.isFinite ? max(0, min(1, newValue)) : 0
            applyGains()
        }
    }

    private func applyGains() {
        let gains = MixMath.mixGains(
            crossfader: storedCrossfader, volumeA: volumes[0], volumeB: volumes[1],
            loadedA: shadows[0].frames > 0, loadedB: shadows[1].frames > 0)
        mixers[0].outputVolume = Float(gains.a)
        mixers[1].outputVolume = Float(gains.b)
        engine.mainMixerNode.outputVolume = Float(storedMasterVolume)
    }

    /// Repete o trecho dado enquanto o deck toca. `nil` desliga, e a faixa segue de onde está.
    func setLoop(_ range: ClosedRange<Double>?, for deck: DeckID) {
        let index = deck.rawValue
        var command = DeckCommand()
        command.setsLoop = true
        if let range {
            let start = Int((range.lowerBound * DeckAudio.sampleRate).rounded())
            let end = Int((range.upperBound * DeckAudio.sampleRate).rounded())
            guard start >= 0, end > start, end <= shadows[index].frames else { return }
            command.loopStart = start
            command.loopEnd = end
        } else if shadows[index].loop == nil {
            return
        }
        shadows[index].loop = range
        send([(deck, command)])
    }

    // MARK: - Conversa com a linha de áudio

    private func send(_ commands: [(DeckID, DeckCommand)]) {
        serial += 1
        var a: DeckCommand?
        var b: DeckCommand?
        for (deck, var command) in commands {
            command.serial = serial
            lastPosted[deck.rawValue] = serial
            if deck == .a { a = command } else { b = command }
        }
        if isRendering {
            transport.post(a: a, b: b)
        } else {
            // Motor parado: a linha de áudio não está rodando, então dá para aplicar aqui mesmo.
            transport.applyNow(a: a, b: b)
        }
        idleSince = nil
    }

    /// Liga o som, se ainda não estiver ligado. `false` se o Mac não tiver saída de áudio.
    private func ensureRunning() -> Bool {
        guard let output else { return true }
        if output.isRunning { return true }
        do {
            try output.start()
        } catch {
            return false
        }
        if timer == nil {
            let newTimer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            RunLoop.main.add(newTimer, forMode: .common)
            timer = newTimer
        }
        return true
    }

    /// Lê da linha de áudio onde cada deck está. Um timer chama 30 vezes por segundo enquanto o som está ligado.
    func refresh() {
        for index in shadows.indices {
            let core = transport.cores[index]
            // Enquanto a linha de áudio não aplicou o último pedido, vale o que a interface já sabe.
            guard core.publishedSerial >= lastPosted[index] else { continue }
            var shadow = shadows[index]
            shadow.frame = core.publishedFrame
            shadow.playing = core.publishedPlaying
            if shadow != shadows[index] { shadows[index] = shadow }
        }
        releaseRetired()
        stopWhenIdle()
    }

    private func releaseRetired() {
        if !retired.isEmpty {
            retired.removeAll { !isRendering || transport.cores[$0.deck].publishedSerial >= $0.serial }
        }
        if !retiredStems.isEmpty {
            retiredStems.removeAll { !isRendering || transport.cores[$0.deck].publishedSerial >= $0.serial }
        }
    }

    /// Com tudo parado há alguns segundos, desliga a saída de som, para o Mac poder dormir.
    private func stopWhenIdle() {
        guard let output, output.isRunning else { return }
        let settled = shadows.indices.allSatisfy { !shadows[$0].playing && transport.cores[$0].publishedSerial >= lastPosted[$0] }
        guard settled else {
            idleSince = nil
            return
        }
        guard let since = idleSince else {
            idleSince = Date()
            return
        }
        guard Date().timeIntervalSince(since) > 3 else { return }
        output.pause()
        transport.applyNow(a: nil, b: nil)
        timer?.invalidate()
        timer = nil
        idleSince = nil
        releaseRetired()
    }

    // MARK: - Renderização manual (testes e exportação)

    /// O que sairia no alto-falante nos próximos `seconds`. Só no motor criado com `offline: true`.
    /// Chamadas seguidas continuam uma da outra, sem perder nem repetir quadros.
    func renderOffline(seconds: Double) throws -> (left: [Float], right: [Float]) {
        try renderOffline(frames: Int((max(0, seconds) * DeckAudio.sampleRate).rounded()))
    }

    func renderOffline(frames: Int) throws -> (left: [Float], right: [Float]) {
        guard mode != .speaker, engine.isRunning, let offlineBridge else { throw DeckEngineError.notOffline }
        var left = [Float](repeating: 0, count: max(0, frames))
        var right = left
        guard frames > 0 else { return (left, right) }
        left.withUnsafeMutableBufferPointer { leftPointer in
            right.withUnsafeMutableBufferPointer { rightPointer in
                offlineBridge.pull(frames: frames, left: leftPointer.baseAddress!, right: rightPointer.baseAddress)
            }
        }
        return (left, right)
    }
}
