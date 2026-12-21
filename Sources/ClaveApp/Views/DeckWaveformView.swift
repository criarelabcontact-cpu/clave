import ClaveLanguage
import ClaveEngine
import SwiftUI

/// A onda de um deck: posição, cues, energia de cada trecho e o trecho em loop. Com zoom, acompanha a posição.
struct DeckWaveformView: View {
    let decks: DecksModel
    let deck: DeckID

    private static let flagHeight: CGFloat = 17
    private static let energyHeight: CGFloat = 15

    /// O trecho da faixa que aparece: tudo, ou uma janela em volta da posição quando há zoom.
    static func window(duration: Double, time: Double, zoom: Int) -> ClosedRange<Double> {
        guard zoom > 1, duration > 0 else { return 0...max(duration, 0.001) }
        let span = duration / Double(zoom)
        let start = max(0, min(duration - span, time - span / 2))
        return start...(start + span)
    }

    var body: some View {
        let state = decks.state(deck)
        let duration = max(decks.engine.duration(deck), state.track?.duration ?? 0, 0.001)
        let time = decks.engine.time(deck)
        let window = Self.window(duration: duration, time: time, zoom: state.zoom)
        let span = window.upperBound - window.lowerBound
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            ZStack(alignment: .topLeading) {
                wave(state: state, window: window, duration: duration, time: time)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                let fraction = max(0, min(1, value.location.x / width))
                                decks.clickWave(deck, at: window.lowerBound + Double(fraction) * span)
                            })
                if let loop = decks.engine.loop(deck) {
                    let left = max(0, CGFloat((loop.lowerBound - window.lowerBound) / span) * width)
                    let right = min(width, CGFloat((loop.upperBound - window.lowerBound) / span) * width)
                    if right > left {
                        Rectangle()
                            .fill(Color.brandAccent.opacity(0.22))
                            .frame(width: right - left, height: height)
                            .offset(x: left)
                            .allowsHitTesting(false)
                    }
                }
                energyLabels(state: state, window: window, width: width, height: height, duration: duration)
                ForEach(state.cues) { cue in
                    if window.contains(cue.time) {
                        flag(cue, selected: state.selectedCueID == cue.id, height: height)
                            .offset(x: CGFloat((cue.time - window.lowerBound) / span) * width)
                    }
                }
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: 1.5, height: height)
                    .offset(x: CGFloat((time - window.lowerBound) / span) * width - 0.75)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel(L("Onda do deck \(deck.letter)"))
    }

    private func wave(state: DeckState, window: ClosedRange<Double>, duration: Double, time: Double) -> some View {
        let peaks = state.waveform
        let accent = state.track?.key.map(KeyPalette.color(for:)) ?? Color.brandAccent
        return Canvas { context, size in
            guard let peaks, !peaks.maxs.isEmpty else { return }
            let top = Self.flagHeight
            let bottom = size.height - Self.energyHeight
            let middle = (top + bottom) / 2
            let half = (bottom - top) / 2
            let columns = max(1, Int(size.width))
            let count = peaks.maxs.count
            let span = window.upperBound - window.lowerBound
            var played = Path()
            var remaining = Path()
            for column in 0..<columns {
                let from = window.lowerBound + Double(column) / Double(columns) * span
                let to = window.lowerBound + Double(column + 1) / Double(columns) * span
                let first = max(0, min(count - 1, Int(from / duration * Double(count))))
                let last = max(first + 1, min(count, Int((to / duration * Double(count)).rounded(.up))))
                var high: Float = 0
                var low: Float = 0
                for index in first..<last {
                    high = max(high, peaks.maxs[index])
                    low = min(low, peaks.mins[index])
                }
                let y1 = middle - CGFloat(min(1, high)) * half
                let y2 = middle - CGFloat(max(-1, low)) * half
                let bar = CGRect(x: CGFloat(column), y: y1, width: 1, height: max(1, y2 - y1))
                if from < time {
                    played.addRect(bar)
                } else {
                    remaining.addRect(bar)
                }
            }
            context.fill(remaining, with: .color(accent.opacity(0.6)))
            context.fill(played, with: .color(accent))
        }
    }

    /// O número da energia embaixo de cada trecho entre dois cues.
    private func energyLabels(
        state: DeckState, window: ClosedRange<Double>, width: CGFloat, height: CGFloat, duration: Double
    ) -> some View {
        let cues = state.cues
        let energies = state.segmentEnergies
        let end = state.analyzedSeconds > 0 ? min(state.analyzedSeconds, duration) : duration
        let bounds = cues.map(\.time) + [max(end, cues.last?.time ?? 0)]
        let span = window.upperBound - window.lowerBound
        return ForEach(Array(cues.indices), id: \.self) { index in
            if index < energies.count, energies[index] > 0 {
                let left = max(0, CGFloat((bounds[index] - window.lowerBound) / span) * width)
                let right = min(width, CGFloat((bounds[index + 1] - window.lowerBound) / span) * width)
                if right - left > 14 {
                    Text("\(energies[index])")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: right - left, height: Self.energyHeight)
                        .offset(x: left, y: height - Self.energyHeight)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// A bandeira de um cue. Clicar leva o deck até ele; durante o teste de mashup, leva as duas faixas.
    private func flag(_ cue: CuePoint, selected: Bool, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(selected ? Color.brandAccent : Color.primary.opacity(0.75))
                .frame(width: 1, height: height)
            Text(cue.name.replacingOccurrences(of: L("Cue "), with: ""))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5)
                .frame(height: 15)
                .foregroundStyle(selected ? Color.brandOnColor : Color.brandBackground)
                .background(selected ? Color.brandAccent : Color.primary.opacity(0.85))
                .onTapGesture { decks.clickCue(deck, id: cue.id) }
                .contextMenu {
                    Button(L("Ir para este cue")) { decks.clickCue(deck, id: cue.id) }
                    Button(L("Apagar cue"), role: .destructive) { decks.deleteCue(deck, id: cue.id) }
                }
                .help(L("\(cue.name): clique para ir até aqui. No teste de mashup, as duas faixas vão juntas."))
                .accessibilityLabel(L("\(cue.name) do deck \(deck.letter)"))
        }
    }
}
