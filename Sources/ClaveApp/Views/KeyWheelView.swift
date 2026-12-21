import ClaveLanguage
import ClaveEngine
import SwiftUI

/// A roda de tons: 12 casas, menores (A) por dentro e maiores (B) por fora.
/// Com uma faixa carregada, acende o tom dela e os que combinam. Clicar numa casa filtra a tabela por aquele tom.
struct KeyWheelView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let outer = size / 2
            let middle = outer * 0.68
            let inner = outer * 0.36
            let loadedKey = model.loadedTrack?.key
            let compatible = Set(loadedKey?.compatibleKeys ?? [])
            ZStack {
                ForEach(MusicalKey.all, id: \.self) { key in
                    let shape = WheelSlice(
                        number: key.number,
                        innerRadius: key.isMinor ? inner : middle,
                        outerRadius: key.isMinor ? middle : outer)
                    let isLoaded = key == loadedKey
                    let dimmed = loadedKey != nil && !compatible.contains(key)
                    let filtered = model.filter.keys.contains(key)
                    shape
                        .fill(KeyPalette.color(for: key).opacity(dimmed ? 0.28 : 1))
                        .overlay {
                            shape.stroke(
                                isLoaded ? Color.primary : Color.brandSurface,
                                lineWidth: isLoaded ? 2.5 : 1)
                        }
                        .overlay {
                            if filtered {
                                shape.stroke(Color.brandAccentText, lineWidth: 3)
                            }
                        }
                        .contentShape(shape)
                        .onTapGesture { toggleFilter(key) }
                        .help(help(for: key, isLoaded: isLoaded, compatible: !dimmed && loadedKey != nil))
                        .zIndex(isLoaded ? 2 : (filtered ? 1 : 0))

                    Text(model.keyDisplay == .name ? key.name : key.code)
                        .font(.system(size: max(8, size * 0.058), weight: isLoaded ? .bold : .semibold, design: .rounded))
                        .foregroundStyle(KeyPalette.ink.opacity(dimmed ? 0.4 : 1))
                        .position(labelPosition(for: key, size: size, radius: key.isMinor ? (inner + middle) / 2 : (middle + outer) / 2))
                        .allowsHitTesting(false)
                        .zIndex(3)
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func toggleFilter(_ key: MusicalKey) {
        if model.filter.keys.contains(key) {
            model.filter.keys.remove(key)
        } else {
            model.filter.keys.insert(key)
        }
    }

    private func help(for key: MusicalKey, isLoaded: Bool, compatible: Bool) -> String {
        let base = "\(key.code) · \(key.name)"
        if isLoaded { return base + L(" — tom da faixa carregada. Clique para filtrar.") }
        if compatible { return base + L(" — combina com a faixa carregada. Clique para filtrar.") }
        return base + L(" — clique para mostrar só as faixas neste tom.")
    }

    private func labelPosition(for key: MusicalKey, size: CGFloat, radius: CGFloat) -> CGPoint {
        let angle = WheelSlice.centerAngle(number: key.number)
        return CGPoint(x: size / 2 + cos(angle) * radius, y: size / 2 + sin(angle) * radius)
    }
}

/// Uma fatia de anel. A casa 12 fica no topo e os números crescem no sentido horário.
struct WheelSlice: Shape {
    let number: Int
    let innerRadius: CGFloat
    let outerRadius: CGFloat

    /// Ângulo do meio da fatia, em radianos (0 = direita, positivo = sentido horário na tela).
    static func centerAngle(number: Int) -> CGFloat {
        CGFloat(number % 12) * (.pi / 6) - .pi / 2
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let middle = Self.centerAngle(number: number)
        let start = Angle(radians: Double(middle - .pi / 12))
        let end = Angle(radians: Double(middle + .pi / 12))
        var path = Path()
        path.addArc(center: center, radius: outerRadius, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: innerRadius, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}
