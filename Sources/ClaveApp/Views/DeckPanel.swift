import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// Um dos dois decks: onda, acordes, dados da faixa e os controles dela.
struct DeckPanel: View {
    @Environment(AppModel.self) private var model
    let deck: DeckID

    private static let loopSizes: [Double] = [1, 2, 4, 8, 16, 32]

    var body: some View {
        let state = model.decks.state(deck)
        VStack(alignment: .leading, spacing: 6) {
            header(state)
            if state.track == nil {
                empty
            } else {
                HStack(alignment: .top, spacing: 8) {
                    VStack(spacing: 3) {
                        waveArea(state)
                        // Os graus são contados do tom original da faixa: transposta, tudo sobe junto.
                        ChordStrip(
                            chords: state.chords, key: model.decks.chordKey(deck),
                            duration: max(model.decks.engine.duration(deck), state.track?.duration ?? 0, 0.001),
                            currentTime: model.decks.engine.time(deck), window: window(state))
                    }
                    fader
                }
                facts(state)
                controls(state)
                StemRow(deck: deck)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func window(_ state: DeckState) -> ClosedRange<Double> {
        let duration = max(model.decks.engine.duration(deck), state.track?.duration ?? 0, 0.001)
        return DeckWaveformView.window(duration: duration, time: model.decks.engine.time(deck), zoom: state.zoom)
    }

    private func header(_ state: DeckState) -> some View {
        HStack(spacing: 8) {
            Text(deck.letter)
                .font(.headline)
                .frame(width: 24, height: 24)
                .foregroundStyle(Color.brandOnColor)
                .background(Color.brandDeck(deck), in: Circle())
                .accessibilityLabel(L("Deck \(deck.letter)"))
            if let track = state.track {
                Text(track.artist.isEmpty ? track.title : "\(track.artist) – \(track.title)")
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("\(model.decks.engine.time(deck).clockText) / \(model.decks.engine.duration(deck).clockText)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text(deck == .a ? L("Deck A") : L("Deck B"))
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text(deck == .a ? L("Dê dois cliques numa faixa da tabela") : L("A parceira sugerida aparece aqui"))
                .font(.callout.weight(.medium))
            Text(deck == .a
                ? L("Ela vai para este deck, e o Clave procura na coleção quem combina com ela.")
                : L("Use as setas de Ideias, no meio, para trocar de parceira."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func waveArea(_ state: DeckState) -> some View {
        if let message = state.message, model.decks.engine.duration(deck) == 0 {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ZStack(alignment: .topTrailing) {
                DeckWaveformView(decks: model.decks, deck: deck)
                if state.isLoading {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text(L("carregando o som…")).font(.caption)
                    }
                    .padding(5)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(22)
                }
                zoomButtons(state)
            }
            .overlay(alignment: .bottomLeading) {
                if let warning = state.warning {
                    Label(warning, systemImage: "info.circle")
                        .font(.caption2)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.leading, 4)
                        .padding(.bottom, 18)
                        // Sem encostar nos botões de zoom, que ficam à direita na mesma altura.
                        .padding(.trailing, 96)
                        .help(warning)
                }
            }
        }
    }

    private func zoomButtons(_ state: DeckState) -> some View {
        HStack(spacing: 2) {
            Button { model.decks.setZoom(state.zoom / 2, for: deck) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(state.zoom <= 1)
                .help(L("Ver mais da faixa"))
                .accessibilityLabel(L("Diminuir o zoom do deck \(deck.letter)"))
            Text("\(state.zoom)×")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button { model.decks.setZoom(state.zoom * 2, for: deck) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(state.zoom >= 8)
                .help(L("Aproximar a onda"))
                .accessibilityLabel(L("Aumentar o zoom do deck \(deck.letter)"))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(.regularMaterial, in: Capsule())
        .padding(3)
        .offset(y: 62)
    }

    /// O volume do deck, com o valor em decibéis em cima.
    private var fader: some View {
        VStack(spacing: 2) {
            Text(MixMath.decibelText(model.decks.engine.volume(deck)).replacingOccurrences(of: " dB", with: ""))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 34)
            Text("dB").font(.system(size: 8)).foregroundStyle(.tertiary)
            Slider(value: Binding(get: { model.decks.engine.volume(deck) }, set: { model.decks.engine.setVolume($0, for: deck) }), in: 0...1)
                .tint(Color.brandAccent)
                .controlSize(.small)
                .frame(width: 62)
                .rotationEffect(.degrees(-90))
                .frame(width: 22, height: 62)
                .help(L("Volume do deck \(deck.letter)"))
                .accessibilityLabel(L("Volume do deck \(deck.letter)"))
        }
        .frame(width: 34)
    }

    private func facts(_ state: DeckState) -> some View {
        HStack(spacing: 12) {
            Button { model.decks.togglePlay(deck) } label: {
                Image(systemName: model.decks.engine.isPlaying(deck) ? "pause.fill" : "play.fill")
                    .frame(width: 26, height: 26)
                    .background(Color.brandAccent, in: Circle())
                    .foregroundStyle(Color.brandOnColor)
            }
            .buttonStyle(.plain)
            .disabled(model.decks.engine.duration(deck) == 0)
            .help(model.decks.engine.isPlaying(deck) ? L("Pausar este deck") : L("Tocar só este deck"))
            .accessibilityLabel(model.decks.engine.isPlaying(deck) ? L("Pausar o deck \(deck.letter)") : L("Tocar o deck \(deck.letter)"))

            keyMenu(state)
            Text(model.decks.bpmText(deck))
                .monospacedDigit()
                .help(L("O BPM da faixa e, quando muda, o BPM em que ela está tocando"))
            HStack(spacing: 4) {
                Text(L("En.")).foregroundStyle(.secondary)
                Text(state.track?.energy.map(String.init) ?? "—").monospacedDigit()
            }
            .help(L("Energia da faixa, de 1 a 10"))
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    /// O tom em que o deck está soando e, quando foi transposto, a troca ("5A → 12A, +1 semitom").
    /// O botão ao lado abre o menu que sobe ou desce o tom, de 6 semitons abaixo a 6 acima.
    private func keyMenu(_ state: DeckState) -> some View {
        HStack(spacing: 5) {
            Text(L("Tom")).foregroundStyle(.secondary).fixedSize()
            if let key = model.decks.soundingKey(deck) {
                if state.semitones == 0 {
                    KeyChip(key: key, display: .code)
                } else {
                    // Fora do rótulo do menu: dentro dele o macOS só desenha o primeiro texto.
                    Text(model.decks.keyText(deck))
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(KeyPalette.ink)
                        .background(KeyPalette.color(for: key), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .minimumScaleFactor(0.75)
                        .help(L("O tom original da faixa, o tom em que ela está tocando e quantos semitons mudou"))
                }
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
            Menu {
                ForEach(Array(stride(from: 6, through: -6, by: -1)), id: \.self) { semitones in
                    Button {
                        model.decks.setSemitones(semitones, for: deck)
                    } label: {
                        let name = state.track?.key.map { MixMath.transposed($0, by: semitones).code } ?? ""
                        let amount = semitones == 0 ? L("Tom original") : "\(semitones > 0 ? "+" : "−")\(abs(semitones))"
                        Text(semitones == state.semitones ? "✓ \(amount)  \(name)" : "\(amount)  \(name)")
                    }
                }
            } label: {
                Label(L("Mudar o tom do deck \(deck.letter)"), systemImage: "arrow.up.arrow.down")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(state.track?.key == nil)
            .help(deck == .a
                ? L("Mudar o tom deste deck. As ideias são refeitas para o tom novo.")
                : L("Mudar o tom deste deck"))
            .accessibilityLabel(L("Mudar o tom do deck \(deck.letter)"))
        }
    }

    private func controls(_ state: DeckState) -> some View {
        HStack(spacing: 6) {
            Button(L("+ cue")) { model.decks.addCue(deck) }
                .disabled(!model.decks.canEditCues(deck) || state.cues.count >= CueDetector.maxCues)
                .help(state.cues.count >= CueDetector.maxCues
                    ? L("Esta faixa já tem os 8 cues possíveis")
                    : L("Marca um cue no ponto que está tocando"))
            Button(L("Snap cue")) { model.decks.snapCue(deck) }
                .disabled(!model.decks.canEditCues(deck) || state.selectedCueID == nil)
                .help(L("Traz o cue selecionado para o ponto que está tocando"))
            loopMenu
            Spacer(minLength: 0)
            if deck == .b {
                Button(L("Mover para o deck A")) { model.decks.moveBToA() }
                    .help(L("Esta faixa passa para o deck A, e chegam ideias novas para ela"))
            }
        }
        .controlSize(.small)
        .lineLimit(1)
    }

    private var loopMenu: some View {
        let current = model.decks.loopBeats(deck)
        return Menu {
            Button(current == nil ? L("✓ Sem loop") : L("Sem loop")) { model.decks.setLoop(nil, for: deck) }
            Divider()
            ForEach(Self.loopSizes, id: \.self) { beats in
                let label = beats == 1 ? L("1 batida") : L("\(Int(beats)) batidas")
                Button(current == beats ? "✓ \(label)" : label) { model.decks.setLoop(beats, for: deck) }
            }
        } label: {
            Label(current.map { L("Loop \(Int($0))") } ?? L("Loop"), systemImage: "repeat")
        }
        .fixedSize()
        .disabled(model.decks.engine.duration(deck) == 0)
        .help(L("Repete um trecho deste deck, a partir da batida em que ele está, enquanto o outro segue"))
    }
}
