import Foundation

/// Les deux onglets du sélecteur : ambiances et pellicules.
///
/// « Mes ambiances » n'est pas un troisième onglet : c'est une section de
/// l'onglet Ambiances, qui n'apparaît qu'une fois la première créée. Deux
/// onglets, comme demandé, et rien d'enfoui.
public enum LibraryTab: String, CaseIterable, Identifiable, Sendable {
    case ambiances
    case films

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ambiances: "Ambiances"
        case .films: "Pellicules"
        }
    }

    /// L'onglet qui contient ce preset. Par défaut Ambiances : un identifiant
    /// inconnu (preset retiré) ne doit pas faire tomber le sélecteur.
    public static func containing(
        presetID: String,
        in library: [PresetGroup: [FilmPreset]]
    ) -> LibraryTab {
        let inFilms = library[.films]?.contains { $0.id == presetID } ?? false
        return inFilms ? .films : .ambiances
    }
}

/// Une section affichée dans le sélecteur.
public struct LibrarySection: Identifiable, Sendable {
    public let id: String
    public let title: String?
    public let presets: [FilmPreset]
}

/// Ce que montre le sélecteur, pour un onglet donné.
public enum LibraryLayout {
    /// Les sections d'un onglet.
    ///
    /// - Ambiances : les ambiances maison, puis « Mes ambiances » si elles
    ///   existent.
    /// - Pellicules : les pellicules, rien d'autre.
    ///
    /// Une section vide n'est jamais rendue : un titre sans contenu n'apprend
    /// rien à personne.
    public static func sections(
        for tab: LibraryTab,
        ambiances: [FilmPreset],
        films: [FilmPreset],
        mine: [FilmPreset]
    ) -> [LibrarySection] {
        switch tab {
        case .ambiances:
            var result: [LibrarySection] = []
            if !ambiances.isEmpty {
                result.append(LibrarySection(id: "ambiances", title: nil, presets: ambiances))
            }
            if !mine.isEmpty {
                result.append(LibrarySection(id: "mine", title: "Mes ambiances", presets: mine))
            }
            return result
        case .films:
            return films.isEmpty
                ? []
                : [LibrarySection(id: "films", title: nil, presets: films)]
        }
    }

    /// Tous les presets de l'onglet, à plat — pour compter ou retrouver.
    public static func flatten(_ sections: [LibrarySection]) -> [FilmPreset] {
        sections.flatMap(\.presets)
    }
}
