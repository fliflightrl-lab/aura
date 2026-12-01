import AuraCore
import SwiftUI

/// Le sélecteur d'ambiances et de pellicules, ouvert depuis le petit carré.
///
/// Deux onglets seulement. L'image reste visible derrière : choisir un rendu
/// se juge sur l'image, pas sur une liste. La feuille est donc basse, et un
/// appui sur une entrée change le rendu immédiatement sans la fermer.
struct PresetPicker: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var tab: LibraryTab
    let selectedID: String
    let ambiances: [FilmPreset]
    let films: [FilmPreset]
    let mood: [FilmPreset]
    let mine: [FilmPreset]
    let onSelect: (FilmPreset) -> Void
    let onCreate: () -> Void
    let onEdit: (FilmPreset) -> Void

    private let columns = [GridItem(.adaptive(minimum: 148), spacing: 10)]

    var body: some View {
        VStack(spacing: 14) {
            tabSwitch

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 9) {
                            if let title = section.title {
                                Text(title.uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .tracking(1.3)
                                    .opacity(0.45)
                            }
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(section.presets) { entry in
                                    card(entry, editable: section.id == "mine")
                                }
                            }
                        }
                    }

                    if tab == .ambiances {
                        Button(action: onCreate) {
                            Label("Créer une ambiance", systemImage: "plus")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
                        .accessibilityHint("Part de l'ambiance sélectionnée")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .padding(.top, 18)
        .presentationDetents([.fraction(0.46), .large])
        .presentationBackground(.ultraThinMaterial)
        .presentationDragIndicator(.visible)
    }

    private var sections: [LibrarySection] {
        LibraryLayout.sections(for: tab, ambiances: ambiances, films: films, mine: mine, mood: mood)
    }

    // MARK: Onglets

    private var tabSwitch: some View {
        HStack(spacing: 3) {
            ForEach(LibraryTab.allCases) { candidate in
                Button {
                    withAnimation(.snappy(duration: 0.18)) { tab = candidate }
                } label: {
                    Text(candidate.title)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background {
                            if tab == candidate {
                                Capsule().fill(.primary.opacity(0.16))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == candidate ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.primary.opacity(0.06)))
    }

    // MARK: Fiches

    private func card(_ entry: FilmPreset, editable: Bool) -> some View {
        let isSelected = entry.id == selectedID
        return Button {
            onSelect(entry)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.name)
                        .font(.system(size: 15, weight: .regular, design: .serif))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if editable {
                        Button { onEdit(entry) } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12))
                                .frame(width: 28, height: 28)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .opacity(0.6)
                        .accessibilityLabel("Modifier \(entry.name)")
                    }
                }
                Text(entry.stock.uppercased())
                    .font(.system(size: 9, weight: .medium))
                    .tracking(1.1)
                    .opacity(0.5)
                Text(entry.note)
                    .font(.system(size: 11))
                    .opacity(0.45)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.primary.opacity(isSelected ? 0.16 : 0.05))
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AuraTheme.gold, lineWidth: 1.2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.name), \(entry.stock)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
