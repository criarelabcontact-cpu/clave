import ClaveLanguage
import AppKit
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// Mostra como a capa escolhida fica: grande e na lista de um player, que é onde ela aparece pequena.
struct CoverPreviewView: View {
    let style: CoverStyle
    let display: KeyDisplay
    let leadingZero: Bool
    /// Uma capa da coleção para servir de exemplo; sem ela a prévia usa um fundo liso.
    let original: Data?

    private var image: NSImage? {
        let key = MusicalKey(code: "6A")!
        if style == .original { return original.flatMap(NSImage.init(data:)) }
        let text = TagPlanner.keyText(key, display: display == .name ? .name : .code, leadingZero: leadingZero)
        return CoverRenderer.render(original: original, key: key, keyText: text, energy: 6, style: style)
            .flatMap(NSImage.init(data:))
    }

    var body: some View {
        let image = image
        HStack(alignment: .top, spacing: 18) {
            cover(image, side: 150)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Na lista do player"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    row(image, title: L("Nome da música"), artist: L("Artista"), bpm: "124", highlighted: true)
                    row(nil, title: L("Outra faixa"), artist: L("Outro artista"), bpm: "126", highlighted: false)
                }
                .background(Color.black, in: RoundedRectangle(cornerRadius: 8))
                .frame(width: 290)
            }
        }
        .padding(.vertical, 4)
    }

    private func row(_ image: NSImage?, title: String, artist: String, bpm: String, highlighted: Bool) -> some View {
        HStack(spacing: 10) {
            cover(image, side: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(.white)
                Text(artist).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Text(bpm).font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
        }
        .padding(8)
        .background(highlighted ? Color.white.opacity(0.14) : .clear)
    }

    @ViewBuilder
    private func cover(_ image: NSImage?, side: CGFloat) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side / 12))
        } else {
            RoundedRectangle(cornerRadius: side / 12)
                .fill(Color.gray.opacity(0.35))
                .frame(width: side, height: side)
                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
        }
    }
}
