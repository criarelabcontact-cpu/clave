import SwiftUI

/// Os tempos da abertura do app: o símbolo da marca aparece batendo a clave, e depois vem o app.
enum SplashTimeline {
    /// A clave de son 3-2 em 16 tempos: os tempos em que há batida.
    static let steps = [0, 3, 6, 10, 12]
    /// Quanto dura cada um dos 16 tempos, em segundos.
    static let stepSeconds = 0.11
    /// A espera antes da primeira batida.
    static let lead = 0.35
    /// Quando o nome "clave" aparece.
    static let wordmarkTime = lead + 13 * stepSeconds + 0.2
    /// Quanto dura a abertura inteira, até o app aparecer.
    static let total = 3.0
    /// Com "reduzir movimento" ligado no Mac: o logo aparece parado, por menos tempo.
    static let reducedTotal = 1.2
    /// Quanto dura a passagem da abertura para o app.
    static let fade = 0.45

    /// Quando a conta `index` aparece.
    static func beadTime(_ index: Int) -> Double {
        lead + Double(steps[index]) * stepSeconds
    }

    /// Onde fica a conta `index`: graus a partir do alto, no sentido do relógio. A primeira batida fica na
    /// ponta de baixo do C.
    static func beadAngle(_ index: Int) -> Double {
        (135 + Double(steps[index]) * 22.5).truncatingRemainder(dividingBy: 360)
    }

    /// Quanto do arco já foi desenhado no instante `time` (0 a 1). O arco cobre 12 dos 16 tempos e chega a
    /// cada conta na hora em que ela aparece.
    static func arcProgress(at time: Double) -> Double {
        max(0, min(1, (time - lead) / (12 * stepSeconds)))
    }
}

/// O arco do símbolo: três quartos de círculo, da primeira batida (embaixo, à direita) até a última (em
/// cima, à direita), no sentido do relógio. Desenhado num quadro de 256, como em `marca/logo`.
struct ClaveArc: Shape {
    static let radius = 84.0

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 256
        var path = Path()
        for step in 0...90 {
            let angle = (135 + Double(step) * 3) * Double.pi / 180
            let point = CGPoint(
                x: rect.midX + Self.radius * scale * sin(angle), y: rect.midY - Self.radius * scale * cos(angle))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// O nome "clave" da marca: letras de traço único, feitas com o mesmo anel do símbolo.
struct ClaveWordmark: Shape {
    /// As medidas do desenho original (ver `marca/ferramentas/marca.py`).
    static let size = CGSize(width: 324.213, height: 97)
    static let strokeWidth = 11.0

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.size.width, rect.height / Self.size.height)
        let originX = rect.midX - Self.size.width * scale / 2
        let originY = rect.midY - Self.size.height * scale / 2 - 8.5 * scale
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: originX + x * scale, y: originY + y * scale) }
        let r = 30.0, base = 100.0, middle = 70.0, top = 40.0, half = Self.strokeWidth / 2
        let k = r * sin(Double.pi / 4)
        let c = r + half
        let l = c + k + half + 10 + half
        let a = l + half + 15 + half + r
        let stem = a + r
        let v = stem + half + 11 + half
        let width = 27.0
        let e = v + 2 * width + half + 8 + half + r
        var path = Path()
        /// Um arco de círculo, de `from` a `to` graus (a partir do alto, no sentido do relógio).
        func arc(_ center: Double, from: Double, to: Double, moving: Bool) {
            let count = Int(abs(to - from) / 3)
            for step in 0...count {
                let angle = (from + (to - from) * Double(step) / Double(count)) * Double.pi / 180
                let next = point(center + r * sin(angle), middle - r * cos(angle))
                if step == 0, moving { path.move(to: next) } else { path.addLine(to: next) }
            }
        }
        // c: um anel aberto à direita.
        arc(c, from: 45, to: -225, moving: true)
        // l
        path.move(to: point(l, top - 26))
        path.addLine(to: point(l, base))
        // a: um anel e uma haste.
        arc(a, from: 90, to: -270, moving: true)
        path.move(to: point(stem, top))
        path.addLine(to: point(stem, base))
        // v
        path.move(to: point(v, top))
        path.addLine(to: point(v + width, base))
        path.addLine(to: point(v + 2 * width, top))
        // e: a barra e o anel aberto embaixo, à direita.
        path.move(to: point(e - r, middle))
        path.addLine(to: point(e + r, middle))
        arc(e, from: 90, to: -225, moving: false)
        return path
    }
}

/// O símbolo da marca: o arco e as cinco contas. `progress` desenha o arco aos poucos; `shown` diz quais
/// contas já apareceram.
struct ClaveSymbol: View {
    var progress = 1.0
    var shown = [true, true, true, true, true]
    var ink = Brand.marfim.color
    var first = Brand.ambar.color

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let scale = side / 256
            ZStack {
                ClaveArc()
                    .trim(from: 0, to: progress)
                    .stroke(ink, style: StrokeStyle(lineWidth: 14 * scale, lineCap: .round, lineJoin: .round))
                ForEach(0..<5, id: \.self) { index in
                    let angle = SplashTimeline.beadAngle(index) * Double.pi / 180
                    Circle()
                        .fill(index == 0 ? first : ink)
                        .frame(width: 42 * scale, height: 42 * scale)
                        .scaleEffect(shown[index] ? 1 : 0.01)
                        .opacity(shown[index] ? 1 : 0)
                        .position(
                            x: geometry.size.width / 2 + ClaveArc.radius * scale * sin(angle),
                            y: geometry.size.height / 2 - ClaveArc.radius * scale * cos(angle))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A abertura do app: o logo da Clave por uns segundos, com as contas aparecendo no ritmo da clave.
/// Um clique passa direto para o app.
struct SplashView: View {
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0
    @State private var shown = [false, false, false, false, false]
    @State private var showsWordmark = false
    @State private var finished = false

    var body: some View {
        ZStack {
            Brand.noite.color
            // O brilho de jacarandá atrás do símbolo, como na capa da marca.
            RadialGradient(
                colors: [Brand.jacaranda.color.opacity(0.55), Brand.jacaranda.color.opacity(0)],
                center: .center, startRadius: 0, endRadius: 520)
            VStack(spacing: 36) {
                ClaveSymbol(progress: progress, shown: shown)
                    .frame(width: 270, height: 270)
                ClaveWordmark()
                    .stroke(Brand.marfim.color, style: StrokeStyle(lineWidth: 7.1, lineCap: .round, lineJoin: .round))
                    .frame(width: 210, height: 63)
                    .opacity(showsWordmark ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Clave")
        .accessibilityAddTraits(.isImage)
        .task { await play() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onDone()
    }

    private func play() async {
        let clock = ContinuousClock()
        let start = clock.now
        func wait(until seconds: Double) async {
            try? await clock.sleep(until: start + .milliseconds(Int(seconds * 1_000)))
        }
        if reduceMotion {
            progress = 1
            shown = [true, true, true, true, true]
            showsWordmark = true
            await wait(until: SplashTimeline.reducedTotal)
            finish()
            return
        }
        await wait(until: SplashTimeline.lead)
        // O arco é desenhado a partir da primeira batida e chega a cada conta quando ela aparece.
        withAnimation(.linear(duration: 12 * SplashTimeline.stepSeconds)) { progress = 1 }
        for index in 0..<5 {
            await wait(until: SplashTimeline.beadTime(index))
            withAnimation(.spring(response: 0.26, dampingFraction: 0.5)) { shown[index] = true }
        }
        await wait(until: SplashTimeline.wordmarkTime)
        withAnimation(.easeOut(duration: 0.4)) { showsWordmark = true }
        await wait(until: SplashTimeline.total - SplashTimeline.fade)
        finish()
    }
}

/// Mostra a abertura por cima do app e, quando ela termina, deixa o app aparecer.
struct LaunchContainer<Content: View>: View {
    @State private var showsSplash = true
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            content
                // Durante a abertura a barra do alto fica escondida, para o logo ocupar a janela inteira.
                .toolbar(showsSplash ? .hidden : .automatic, for: .windowToolbar)
            if showsSplash {
                SplashView {
                    withAnimation(.easeInOut(duration: SplashTimeline.fade)) { showsSplash = false }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
    }
}
