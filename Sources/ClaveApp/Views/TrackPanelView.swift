import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// O painel de cima: tocar a faixa carregada, ver a onda e mexer nos cues.
struct TrackPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var showingPiano = false

    var body: some View {
        Group {
            if let track = model.loadedTrack {
                loaded(track)
            } else {
                empty
            }
        }
        .frame(height: 196)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(L("Dê dois cliques numa faixa para ouvir"))
                .font(.headline)
            Text(L("A forma de onda, os cues e a energia de cada trecho aparecem aqui."))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loaded(_ track: Track) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                transport
                if let message = model.panelMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    VStack(spacing: 3) {
                        WaveformView(model: model)
                        ChordStrip(
                            chords: model.chords, key: track.key, duration: max(model.player.duration, 0.001),
                            currentTime: model.player.currentTime)
                    }
                }
            }
            .frame(height: 114)

            HStack(spacing: 10) {
                Text(track.artist.isEmpty ? track.title : "\(track.artist) – \(track.title)")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(model.player.currentTime.clockText) / \(model.player.duration.clockText)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.secondary)
                Slider(value: volumeBinding, in: 0...1)
                    .tint(Color.brandAccent)
                    .frame(width: 90)
                    .controlSize(.small)
                    .help(L("Volume"))
            }

            HStack(spacing: 14) {
                facts(track)
                Divider().frame(height: 16)
                cueControls
                Spacer()
                Button {
                    showingPiano.toggle()
                } label: {
                    Label(L("Piano"), systemImage: "pianokeys")
                }
                .controlSize(.small)
                .help(L("Abre um teclado para conferir o tom de ouvido"))
                .popover(isPresented: $showingPiano, arrowEdge: .bottom) {
                    PianoView(model: model)
                }
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 4) {
            Button { model.loadPreviousTrack() } label: { Image(systemName: "backward.end.fill") }
                .help(L("Faixa anterior"))
                .accessibilityLabel(L("Faixa anterior"))
            Button { model.player.toggle() } label: {
                Image(systemName: model.player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .background(Color.brandAccent, in: Circle())
                    .foregroundStyle(Color.brandOnColor)
            }
            .disabled(model.panelMessage != nil)
            .help(model.player.isPlaying ? L("Pausar (barra de espaço)") : L("Tocar (barra de espaço)"))
            .accessibilityLabel(model.player.isPlaying ? L("Pausar") : L("Tocar"))
            Button { model.loadNextTrack() } label: { Image(systemName: "forward.end.fill") }
                .help(L("Próxima faixa"))
                .accessibilityLabel(L("Próxima faixa"))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func facts(_ track: Track) -> some View {
        HStack(spacing: 6) {
            Text(L("Tom")).foregroundStyle(.secondary)
            if let key = track.key {
                KeyChip(key: key, display: .code)
                Text(key.name)
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
        fact("BPM", track.bpm.map { $0 == $0.rounded() ? String(Int($0)) : String(format: "%.1f", $0) })
        fact(L("Energia"), track.energy.map(String.init))
        if track.state != .ready {
            Text(track.state == .failed ? (track.errorMessage ?? L("erro na análise")) : L("aguardando análise…"))
                .foregroundStyle(.secondary)
        }
    }

    private func fact(_ label: String, _ value: String?) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary)
            Text(value ?? "—")
                .monospacedDigit()
                .foregroundStyle(value == nil ? .tertiary : .primary)
        }
    }

    private var cueControls: some View {
        HStack(spacing: 6) {
            Text(L("Cues")).foregroundStyle(.secondary)
            Button { model.jumpToPreviousCue() } label: { Image(systemName: "arrow.left.circle.fill") }
                .buttonStyle(.plain)
                .disabled(model.cues.isEmpty)
                .help(L("Cue anterior"))
                .accessibilityLabel(L("Cue anterior"))
            Button { model.jumpToNextCue() } label: { Image(systemName: "arrow.right.circle.fill") }
                .buttonStyle(.plain)
                .disabled(model.cues.isEmpty)
                .help(L("Próximo cue"))
                .accessibilityLabel(L("Próximo cue"))
            Button(L("+ cue")) { model.addCueAtPlayhead() }
                .disabled(!model.canEditCues || model.cues.count >= CueDetector.maxCues)
                .help(model.cues.count >= CueDetector.maxCues
                    ? L("Esta faixa já tem os 8 cues possíveis")
                    : L("Marca um cue no ponto que está tocando"))
            Button(L("Snap cue")) { model.snapSelectedCueToPlayhead() }
                .disabled(!model.canEditCues || model.selectedCueID == nil)
                .help(L("Traz o cue selecionado para o ponto que está tocando"))
        }
        .controlSize(.small)
    }

    private var volumeBinding: Binding<Double> {
        Binding(get: { model.player.volume }, set: { model.setVolume($0) })
    }
}
