import ClaveLanguage
import ClaveEngine
import ClaveLibrary
import SwiftUI

/// Título da lista e os quatro filtros: tom, BPM, energia e gênero.
struct FilterBar: View {
    @Environment(AppModel.self) private var model

    static var bpmRanges: [(label: String, range: ClosedRange<Double>)] {
        [
            (L("até 100"), 0...99.99),
            ("100–115", 100...114.99),
            ("115–125", 115...124.99),
            ("125–135", 125...134.99),
            (L("acima de 135"), 135...400),
        ]
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(model.listTitle)
                .font(.headline)
            Text(model.tracks.count == 1 ? L("1 faixa") : L("\(model.tracks.count) faixas"))
                .foregroundStyle(.secondary)
            Spacer()
            keyMenu
            bpmMenu
            energyMenu
            genreMenu
            Button(L("Limpar")) { model.resetFilters() }
                .disabled(!model.filter.hasActiveFilters)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var keyMenu: some View {
        Menu {
            ForEach(MusicalKey.all, id: \.self) { key in
                Toggle(key.text(.both), isOn: keyBinding(key))
            }
        } label: {
            Label(title(L("Tom"), count: model.filter.keys.count), systemImage: "circle.hexagongrid")
        }
        .fixedSize()
    }

    private var bpmMenu: some View {
        Menu {
            Button(L("Todos")) { model.filter.bpmRange = nil }
            Divider()
            ForEach(Self.bpmRanges, id: \.label) { option in
                Toggle(option.label, isOn: bpmBinding(option.range))
            }
        } label: {
            Label(bpmTitle, systemImage: "metronome")
        }
        .fixedSize()
    }

    private var energyMenu: some View {
        Menu {
            ForEach(1...10, id: \.self) { level in
                Toggle(L("Energia \(level)"), isOn: energyBinding(level))
            }
        } label: {
            Label(title(L("Energia"), count: model.filter.energies.count), systemImage: "bolt")
        }
        .fixedSize()
    }

    private var genreMenu: some View {
        Menu {
            if model.genres.isEmpty {
                Text(L("Nenhuma faixa tem gênero escrito"))
            }
            ForEach(model.genres, id: \.self) { genre in
                Toggle(genre, isOn: genreBinding(genre))
            }
        } label: {
            Label(title(L("Gênero"), count: model.filter.genres.count), systemImage: "square.stack.3d.up")
        }
        .fixedSize()
    }

    private func title(_ name: String, count: Int) -> String {
        count == 0 ? name : "\(name) (\(count))"
    }

    private var bpmTitle: String {
        guard let range = model.filter.bpmRange,
              let match = Self.bpmRanges.first(where: { $0.range == range }) else { return "BPM" }
        return L("BPM \(match.label)")
    }

    private func keyBinding(_ key: MusicalKey) -> Binding<Bool> {
        Binding(
            get: { model.filter.keys.contains(key) },
            set: { isOn in
                if isOn { model.filter.keys.insert(key) } else { model.filter.keys.remove(key) }
            })
    }

    private func bpmBinding(_ range: ClosedRange<Double>) -> Binding<Bool> {
        Binding(
            get: { model.filter.bpmRange == range },
            set: { isOn in model.filter.bpmRange = isOn ? range : nil })
    }

    private func energyBinding(_ level: Int) -> Binding<Bool> {
        Binding(
            get: { model.filter.energies.contains(level) },
            set: { isOn in
                if isOn { model.filter.energies.insert(level) } else { model.filter.energies.remove(level) }
            })
    }

    private func genreBinding(_ genre: String) -> Binding<Bool> {
        Binding(
            get: { model.filter.genres.contains(genre) },
            set: { isOn in
                if isOn { model.filter.genres.insert(genre) } else { model.filter.genres.remove(genre) }
            })
    }
}
