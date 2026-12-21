import ClaveLanguage
import AppKit
import ClaveEngine
import SwiftUI

/// A forma de onda da faixa carregada, com a posição, os cues e a energia de cada trecho.
struct WaveformView: View {
    let model: AppModel

    private static let flagHeight: CGFloat = 18
    private static let energyHeight: CGFloat = 18

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let duration = max(model.player.duration, 0.001)
            ZStack(alignment: .topLeading) {
                wave(width: width, height: height, duration: duration)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                let fraction = max(0, min(1, value.location.x / width))
                                model.player.seek(to: fraction * duration)
                            })
                energyLabels(width: width, height: height, duration: duration)
                ForEach(model.cues) { cue in
                    CueFlag(model: model, cue: cue, width: width, height: height, duration: duration)
                }
                // Linha da posição atual.
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: 1.5, height: height)
                    .offset(x: CGFloat(model.player.currentTime / duration) * width - 0.75)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func wave(width: CGFloat, height: CGFloat, duration: Double) -> some View {
        let peaks = model.waveform
        let progress = model.player.currentTime / duration
        let accent = model.loadedTrack?.key.map(KeyPalette.color(for:)) ?? Color.brandAccent
        return Canvas { context, size in
            guard let peaks, !peaks.maxs.isEmpty else { return }
            let top = Self.flagHeight
            let bottom = size.height - Self.energyHeight
            let middle = (top + bottom) / 2
            let half = (bottom - top) / 2
            let columns = max(1, Int(size.width))
            var played = Path()
            var remaining = Path()
            for column in 0..<columns {
                let first = column * peaks.maxs.count / columns
                let last = max(first + 1, (column + 1) * peaks.maxs.count / columns)
                var high: Float = 0
                var low: Float = 0
                for index in first..<min(last, peaks.maxs.count) {
                    high = max(high, peaks.maxs[index])
                    low = min(low, peaks.mins[index])
                }
                let x = CGFloat(column) + 0.5
                let y1 = middle - CGFloat(min(1, high)) * half
                let y2 = middle - CGFloat(max(-1, low)) * half
                let segment = CGRect(x: x - 0.5, y: y1, width: 1, height: max(1, y2 - y1))
                if Double(column) / Double(columns) < progress {
                    played.addRect(segment)
                } else {
                    remaining.addRect(segment)
                }
            }
            context.fill(remaining, with: .color(accent.opacity(0.6)))
            context.fill(played, with: .color(accent))
        }
    }

    /// O número da energia embaixo de cada trecho; no trecho mais largo, por extenso.
    private func energyLabels(width: CGFloat, height: CGFloat, duration: Double) -> some View {
        let cues = model.cues
        let energies = model.segmentEnergies
        let end = model.analyzedSeconds > 0 ? min(model.analyzedSeconds, duration) : duration
        // Cada trecho vai do seu cue até o próximo; o último vai até o fim do que foi analisado.
        let bounds = cues.map(\.time) + [max(end, cues.last?.time ?? 0)]
        let widest = cues.indices.max { bounds[$0 + 1] - bounds[$0] < bounds[$1 + 1] - bounds[$1] }
        return ForEach(Array(cues.indices), id: \.self) { index in
            // Energia 0 quer dizer "sem medida" (trecho depois da parte analisada): não mostra número.
            if index < energies.count, energies[index] > 0 {
                let start = CGFloat(bounds[index] / duration) * width
                let segmentWidth = CGFloat((bounds[index + 1] - bounds[index]) / duration) * width
                if segmentWidth > 16 {
                    Text(index == widest && segmentWidth > 90 ? L("Energia \(energies[index])") : "\(energies[index])")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: segmentWidth, height: Self.energyHeight)
                        .offset(x: start, y: height - Self.energyHeight)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// A bandeira de um cue: clicar seleciona e pula até ele; arrastar muda de lugar.
private struct CueFlag: View {
    let model: AppModel
    let cue: CuePoint
    let width: CGFloat
    let height: CGFloat
    let duration: Double
    @State private var dragOffset: CGFloat?

    var body: some View {
        let baseX = CGFloat(cue.time / duration) * width
        let x = baseX + (dragOffset ?? 0)
        let selected = model.selectedCueID == cue.id
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(selected ? Color.brandAccent : Color.primary.opacity(0.75))
                .frame(width: 1, height: height)
            Text(cue.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 4)
                .frame(height: 16)
                .foregroundStyle(selected ? Color.brandOnColor : Color.brandBackground)
                .background(selected ? Color.brandAccent : Color.primary.opacity(0.85))
                .gesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { dragOffset = $0.translation.width }
                        .onEnded { value in
                            let newX = max(0, min(width, baseX + value.translation.width))
                            dragOffset = nil
                            // Com a tecla Option, o cue fica exatamente onde foi solto, fora da grade.
                            let free = NSEvent.modifierFlags.contains(.option)
                            model.moveCue(id: cue.id, to: Double(newX / width) * duration, snapToGrid: !free)
                        })
                .onTapGesture {
                    model.selectedCueID = cue.id
                    model.player.seek(to: cue.time)
                }
                .contextMenu {
                    Button(L("Ir para este cue")) { model.player.seek(to: cue.time) }
                    Button(L("Apagar cue"), role: .destructive) { model.deleteCue(id: cue.id) }
                }
                .help(L("Clique para pular até aqui. Arraste para mudar de lugar."))
        }
        .offset(x: x)
    }
}
