import ClaveEngine
import ClaveStems
import SwiftUI

/// As cores dos 24 tons: uma cor por casa do círculo, mais clara para os tons maiores (letra B).
/// São as da marca: doze matizes com a mesma luz, para nenhum tom gritar mais que o outro.
enum KeyPalette {
    static func color(for key: MusicalKey) -> Color {
        Brand.key(key).color
    }

    /// A cor do que vai escrito em cima da cor de um tom (a mesma nos modos claro e escuro).
    static let ink = Brand.tinta.color
}

/// As cores das quatro partes da faixa (as da marca: ver `marca/cores.json`).
enum StemPalette {
    static func color(for kind: StemKind) -> Color {
        Brand.stem(kind).color
    }
}

/// A pastilha colorida com o tom da faixa.
struct KeyChip: View {
    let key: MusicalKey
    let display: KeyDisplay

    var body: some View {
        Text(key.text(display))
            .font(.system(.callout, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(KeyPalette.ink)
            .background(KeyPalette.color(for: key), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .fixedSize()
    }
}

extension Double {
    /// "5:12" ou "1:02:07".
    var clockText: String {
        guard isFinite, self >= 0 else { return "—" }
        let total = Int(self.rounded())
        let hours = total / 3_600, minutes = (total % 3_600) / 60, seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

/// O botão principal de uma tela: âmbar com texto escuro, como na marca. Fica âmbar mesmo com a janela em
/// segundo plano (o botão de destaque do sistema fica cinza, e o texto escuro some nele).
struct BrandButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.brandOnColor.opacity(isEnabled ? 1 : 0.55))
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(
                Color.brandAccent.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
