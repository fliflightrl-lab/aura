import Foundation

/// Les onglets du sélecteur : ambiances, pellicules, et les émulations
/// mood.camera.
///
/// « Mes ambiances » n'est pas un onglet : c'est une section de l'onglet
/// Ambiances, qui n'apparaît qu'une fois la première créée.
public enum LibraryTab: String, CaseIterable, Identifiable, Sendable {
    case ambiances
    case films
    case mood

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ambiances: "Ambiances"
        case .films: "Pellicules"
        case .mood: "mood.camera"
        }
    }

    /// L'onglet qui contient ce preset. Par défaut Ambiances : un identifiant
    /// inconnu (preset retiré) ne doit pas faire tomber le sélecteur.
    public static func containing(
        presetID: String,
        films: [FilmPreset],
        mood: [FilmPreset]
    ) -> LibraryTab {
        if mood.contains(where: { $0.id == presetID }) { return .mood }
        if films.contains(where: { $0.id == presetID }) { return .films }
        return .ambiances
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
    /// - mood.camera : les émulations mood.camera.
    ///
    /// Une section vide n'est jamais rendue : un titre sans contenu n'apprend
    /// rien à personne.
    public static func sections(
        for tab: LibraryTab,
        ambiances: [FilmPreset],
        films: [FilmPreset],
        mine: [FilmPreset],
        mood: [FilmPreset]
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
        case .mood:
            return mood.isEmpty
                ? []
                : [LibrarySection(id: "mood", title: nil, presets: mood)]
        }
    }

    /// Tous les presets de l'onglet, à plat — pour compter ou retrouver.
    public static func flatten(_ sections: [LibrarySection]) -> [FilmPreset] {
        sections.flatMap(\.presets)
    }
}
