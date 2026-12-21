import ClaveLanguage
import ClaveEngine
import SwiftUI

/// A faixa de acordes que fica embaixo de uma onda: o grau de cada trecho dentro do tom, com o que está tocando em destaque.
struct ChordStrip: View {
    let chords: [ChordEvent]
    let key: MusicalKey?
    let duration: Double
    let currentTime: Double
    /// O trecho da faixa que está à vista (com zoom). Sem isto, a faixa inteira.
    var window: ClosedRange<Double>?

    var body: some View {
        Canvas { context, size in
            let start = window?.lowerBound ?? 0
            let span = max(0.001, (window?.upperBound ?? duration) - start)
            for (index, event) in chords.enumerated() {
                guard let chord = event.chord else { continue }
                let end = index + 1 < chords.count ? chords[index + 1].time : duration
                let left = max(0, CGFloat((event.time - start) / span) * size.width)
                let right = min(size.width, CGFloat((end - start) / span) * size.width)
                guard right - left > 1.5 else { continue }
                let box = CGRect(x: left + 0.5, y: 0, width: right - left - 1, height: size.height)
                let playing = currentTime >= event.time && currentTime < end
                context.fill(
                    Path(roundedRect: box, cornerRadius: 3),
                    with: .color(playing ? Color.brandAccent : Color.secondary.opacity(0.16)))
                if box.width > 15 {
                    let label = key.map { ChordNotation.roman(chord, in: $0) } ?? chord.name
                    context.draw(
                        Text(label).font(.system(size: 9, weight: .semibold)).foregroundColor(playing ? Color.brandOnColor : .secondary),
                        at: CGPoint(x: box.midX, y: box.midY))
                }
            }
        }
        .frame(height: 14)
        .help(L("Os acordes da faixa: o grau de cada um dentro do tom"))
        .accessibilityLabel(L("Acordes da faixa"))
    }
}
