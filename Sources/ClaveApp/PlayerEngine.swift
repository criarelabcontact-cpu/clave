import AVFoundation
import ClaveEngine
import Observation

/// Toca a faixa carregada e, por cima dela, as notas do piano.
@MainActor
@Observable
final class PlayerEngine {
    private(set) var isPlaying = false
    private(set) var currentTime = 0.0
    private(set) var duration = 0.0
    private(set) var hasTrack = false

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let player = AVAudioPlayerNode()
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var temporaryFile: URL?
    /// Quadro do arquivo em que começou o trecho agendado agora.
    @ObservationIgnored private var startFrame: AVAudioFramePosition = 0
    @ObservationIgnored private var isScheduled = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var storedVolume = 0.8
    @ObservationIgnored private let synth: PianoSynth
    @ObservationIgnored private let pianoNode: AVAudioSourceNode

    init() {
        let pianoFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let synth = PianoSynth(sampleRate: pianoFormat.sampleRate)
        self.synth = synth
        pianoNode = AVAudioSourceNode(format: pianoFormat) { _, _, frameCount, audioBufferList in
            synth.render(frameCount: Int(frameCount), buffers: UnsafeMutableAudioBufferListPointer(audioBufferList))
            return noErr
        }
        engine.attach(player)
        engine.attach(pianoNode)
        engine.connect(player, to: engine.mainMixerNode, format: nil)
        engine.connect(pianoNode, to: engine.mainMixerNode, format: pianoFormat)
    }

    /// Toca uma nota do piano por cima da música (60 = Dó central).
    func playNote(midi: Int) {
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return
        }
        synth.noteOn(midi: midi)
    }

    var volume: Double {
        get {
            access(keyPath: \.volume)
            return storedVolume
        }
        set {
            withMutation(keyPath: \.volume) {
                storedVolume = max(0, min(1, newValue))
                player.volume = Float(storedVolume)
            }
        }
    }

    /// Carrega um arquivo, parado no começo. Lança se o arquivo não existir ou não for áudio.
    func load(url: URL) throws {
        unload()
        // OGG toca a partir de um WAV temporário, apagado quando a faixa sai do player.
        let temporary = OggAudio.isOgg(url) ? try OggAudio.temporaryWav(for: url) : nil
        let newFile: AVAudioFile
        do {
            newFile = try AVAudioFile(forReading: temporary ?? url)
        } catch {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
            throw error
        }
        temporaryFile = temporary
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: newFile.processingFormat)
        player.volume = Float(storedVolume)
        file = newFile
        duration = Double(newFile.length) / newFile.processingFormat.sampleRate
        hasTrack = true
    }

    func unload() {
        generation += 1
        player.stop()
        stopTimer()
        file = nil
        if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
        temporaryFile = nil
        startFrame = 0
        isScheduled = false
        isPlaying = false
        currentTime = 0
        duration = 0
        hasTrack = false
    }

    func play() {
        guard let file, !isPlaying else { return }
        if startFrame >= file.length { startFrame = 0 }          // no fim: recomeça
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return
        }
        if !isScheduled { schedule(file, from: startFrame) }
        player.play()
        isPlaying = true
        startTimer()
    }

    func pause() {
        guard isPlaying else { return }
        refreshTime()
        player.pause()
        isPlaying = false
        stopTimer()
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func seek(to seconds: Double) {
        guard let file else { return }
        let sampleRate = file.processingFormat.sampleRate
        let frame = AVAudioFramePosition(max(0, min(duration, seconds)) * sampleRate)
        let wasPlaying = isPlaying
        generation += 1
        player.stop()
        isScheduled = false
        startFrame = min(frame, max(0, file.length - 1))
        currentTime = Double(startFrame) / sampleRate
        if wasPlaying {
            schedule(file, from: startFrame)
            player.play()
        }
    }

    // MARK: - Apoio

    private func schedule(_ file: AVAudioFile, from frame: AVAudioFramePosition) {
        let remaining = file.length - frame
        guard remaining > 0 else { return }
        generation += 1
        let current = generation
        player.scheduleSegment(
            file, startingFrame: frame, frameCount: AVAudioFrameCount(remaining), at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor in self?.reachedEnd(generation: current) }
        }
        isScheduled = true
    }

    /// Chamado quando o trecho agendado termina de tocar. Ignora avisos de trechos já cancelados.
    private func reachedEnd(generation finished: Int) {
        guard finished == generation, let file else { return }
        player.stop()
        isScheduled = false
        isPlaying = false
        stopTimer()
        startFrame = file.length
        currentTime = duration
    }

    private func refreshTime() {
        guard let file, isPlaying,
              let nodeTime = player.lastRenderTime, nodeTime.isSampleTimeValid,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return }
        let sampleRate = file.processingFormat.sampleRate
        let position = Double(startFrame) + Double(playerTime.sampleTime) * sampleRate / playerTime.sampleRate
        currentTime = max(0, min(duration, position / sampleRate))
    }

    private func startTimer() {
        stopTimer()
        let newTimer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshTime() }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
