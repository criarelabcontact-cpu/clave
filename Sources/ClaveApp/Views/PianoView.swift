import ClaveLanguage
import ClaveEngine
import SwiftUI

/// Duas oitavas de piano para conferir o tom de ouvido. As notas da escala da faixa ficam marcadas.
struct PianoView: View {
    let model: AppModel

    private static let firstNote = 48          // Dó3
    private static let octaves = 2
    private static let whiteSteps = [0, 2, 4, 5, 7, 9, 11]
    /// Depois de qual tecla branca (dentro da oitava) fica cada tecla preta.
    private static let blackKeys: [(afterWhite: Int, step: Int)] = [(0, 1), (1, 3), (3, 6), (4, 8), (5, 10)]
    private static let majorScale: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
    private static let minorScale: Set<Int> = [0, 2, 3, 5, 7, 8, 10]

    private let whiteWidth: CGFloat = 30
    private let whiteHeight: CGFloat = 120

    var body: some View {
        let key = model.loadedTrack?.key
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Piano"))
                    .font(.headline)
                Spacer()
                if let key {
                    KeyChip(key: key, display: .both)
                }
            }
            Text(key == nil
                ? L("Toque as teclas por cima da música para achar o tom de ouvido.")
                : L("As teclas marcadas são as notas do tom da faixa. A tônica tem um ponto maior."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<(Self.octaves * 7), id: \.self) { index in
                        let midi = Self.firstNote + (index / 7) * 12 + Self.whiteSteps[index % 7]
                        whiteKey(midi: midi, key: key)
                    }
                }
                ForEach(0..<Self.octaves, id: \.self) { octave in
                    ForEach(Self.blackKeys, id: \.step) { black in
                        let midi = Self.firstNote + octave * 12 + black.step
                        blackKey(midi: midi, key: key)
                            .offset(x: CGFloat(octave * 7 + black.afterWhite + 1) * whiteWidth - whiteWidth * 0.3)
                    }
                }
            }
            .frame(width: whiteWidth * CGFloat(Self.octaves * 7), height: whiteHeight)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .padding(16)
        .frame(width: whiteWidth * CGFloat(Self.octaves * 7) + 32)
    }

    private func whiteKey(midi: Int, key: MusicalKey?) -> some View {
        Button {
            model.player.playNote(midi: midi)
        } label: {
            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(Color.white)
                    .overlay(Rectangle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                marker(midi: midi, key: key, onDark: false)
                    .padding(.bottom, 8)
            }
            .frame(width: whiteWidth, height: whiteHeight)
        }
        .buttonStyle(PianoKeyStyle())
        .accessibilityLabel(Self.noteName(midi))
    }

    private func blackKey(midi: Int, key: MusicalKey?) -> some View {
        Button {
            model.player.playNote(midi: midi)
        } label: {
            ZStack(alignment: .bottom) {
                Rectangle().fill(Color.black)
                marker(midi: midi, key: key, onDark: true)
                    .padding(.bottom, 6)
            }
            .frame(width: whiteWidth * 0.6, height: whiteHeight * 0.62)
        }
        .buttonStyle(PianoKeyStyle())
        .accessibilityLabel(Self.noteName(midi))
    }

    @ViewBuilder
    private func marker(midi: Int, key: MusicalKey?, onDark: Bool) -> some View {
        if let key {
            let degree = ((midi - key.tonic) % 12 + 12) % 12
            let inScale = (key.isMinor ? Self.minorScale : Self.majorScale).contains(degree)
            if inScale {
                Circle()
                    .fill(KeyPalette.color(for: key))
                    .overlay(Circle().stroke(onDark ? Color.white.opacity(0.7) : Color.black.opacity(0.5), lineWidth: 0.75))
                    .frame(width: degree == 0 ? 13 : 8, height: degree == 0 ? 13 : 8)
            }
        }
    }

    static func noteName(_ midi: Int) -> String {
        let names = [L("Dó"), L("Dó sustenido"), L("Ré"), L("Ré sustenido"), L("Mi"), L("Fá"), L("Fá sustenido"), L("Sol"), L("Sol sustenido"), L("Lá"), L("Lá sustenido"), L("Si")]
        return "\(names[((midi % 12) + 12) % 12]) \(midi / 12 - 1)"
    }
}

/// A tecla escurece um pouco enquanto está apertada.
private struct PianoKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(Color.gray.opacity(configuration.isPressed ? 0.35 : 0))
    }
}
