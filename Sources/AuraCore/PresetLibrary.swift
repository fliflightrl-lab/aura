import Foundation

/// Une entrée de la bibliothèque : le preset de rendu, plus la référence
/// réelle dont il s'inspire.
///
/// La référence est une vraie pellicule ou un vrai boîtier, pas un nom
/// marketing : c'est ce qui permet de dire « ce rendu vise Kodak Portra 400 »
/// et de le corriger quand l'œil dit que ce n'est pas ça.
public struct FilmPreset: Identifiable, Sendable, Equatable {
    public let preset: AmbiancePreset
    /// La pellicule ou le boîtier visé, ex. « Kodak Portra 400 ».
    public let stock: String
    /// Une ligne de description, affichée sous le nom.
    public let note: String

    public var id: String { preset.id }
    public var name: String { preset.name }

    public init(preset: AmbiancePreset, stock: String, note: String) {
        self.preset = preset
        self.stock = stock
        self.note = note
    }
}

/// Les familles de la bibliothèque.
public enum PresetGroup: String, CaseIterable, Identifiable, Sendable {
    /// Ambiances inventées, non rattachées à une pellicule.
    case ambiances
    /// Rendus rattachés à une pellicule ou un boîtier réel.
    case films
    /// Ambiances créées par l'utilisateur. Vide au premier lancement : l'onglet
    /// n'apparaît qu'une fois la première créée.
    case mine

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ambiances: "Ambiances"
        case .films: "Pellicules"
        case .mine: "Mes ambiances"
        }
    }
}

/// La bibliothèque de presets livrée avec l'app.
///
/// Tout est une valeur pure : aucun code de rendu ici, donc tout est testable
/// sans GPU. Les valeurs sont des points de départ calés sur la réponse connue
/// de chaque pellicule, à affiner à l'œil sur l'iPhone.
public enum PresetLibrary {
    // MARK: Ambiances maison

    public static let ambiances: [FilmPreset] = [
        FilmPreset(
            preset: .identity,
            stock: "Aucune",
            note: "Aucun traitement. L'image telle que la caméra la voit."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "brume", name: "Brume",
                exposure: 0.25, temperature: 5600, tint: 0.05,
                saturation: 0.82, contrast: 0.92,
                shadowLift: 0.45, highlightSoftness: 0.35, vignette: 0.2
            ),
            stock: "Ambiance",
            note: "Ombres ouvertes, couleurs délavées, lumière de brouillard."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "braise", name: "Braise",
                exposure: -0.1, temperature: 7600, tint: 0.1,
                saturation: 1.15, contrast: 1.12,
                shadowLift: 0.15, highlightSoftness: 0.2, vignette: 0.4
            ),
            stock: "Ambiance",
            note: "Chaud, dense, contrasté. Fin de journée."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "aube", name: "Aube",
                exposure: 0.35, temperature: 6000, tint: -0.08,
                saturation: 0.9, contrast: 0.95,
                shadowLift: 0.3, highlightSoftness: 0.5, vignette: 0.15
            ),
            stock: "Ambiance",
            note: "Clair, haut perché, presque surexposé. Petit matin."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "nuit", name: "Nuit",
                exposure: -0.4, temperature: 5000, tint: 0.0,
                saturation: 0.75, contrast: 1.25,
                shadowLift: 0.2, highlightSoftness: 0.1, vignette: 0.55
            ),
            stock: "Ambiance",
            note: "Froid, contrasté, vignetté. Basse lumière."
        ),
    ]

    // MARK: Pellicules

    /// Quatorze rendus rattachés à des pellicules qui ont réellement existé.
    ///
    /// Les noms des pellicules sont des marques de leurs fabricants : ils
    /// décrivent la cible du rendu, l'app n'est affiliée à aucun d'eux.
    public static let films: [FilmPreset] = [
        FilmPreset(
            preset: AmbiancePreset(
                id: "portra-400", name: "Portra 400",
                exposure: 0.1, temperature: 6900, tint: 0.02,
                saturation: 0.92, contrast: 0.94,
                shadowLift: 0.35, highlightSoftness: 0.45,
                vignette: 0.1, grain: 0.3, halation: 0.12
            ),
            stock: "Kodak Portra 400",
            note: "Peaux douces, couleurs pastel, ombres ouvertes."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "gold-200", name: "Gold 200",
                exposure: 0.15, temperature: 7300, tint: 0.05,
                saturation: 1.1, contrast: 1.05,
                shadowLift: 0.2, highlightSoftness: 0.3,
                vignette: 0.18, grain: 0.38, halation: 0.18
            ),
            stock: "Kodak Gold 200",
            note: "Doré, chaleureux, le négatif de vacances par excellence."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "ektar-100", name: "Ektar 100",
                exposure: 0.0, temperature: 6700, tint: 0.0,
                saturation: 1.3, contrast: 1.16,
                shadowLift: 0.05, highlightSoftness: 0.12,
                vignette: 0.12, grain: 0.12, halation: 0.08
            ),
            stock: "Kodak Ektar 100",
            note: "Le négatif le plus saturé : rouges profonds, grain quasi nul."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "velvia-50", name: "Velvia 50",
                exposure: -0.1, temperature: 6600, tint: 0.06,
                saturation: 1.45, contrast: 1.22,
                shadowLift: 0.0, highlightSoftness: 0.05,
                vignette: 0.22, grain: 0.1, halation: 0.06
            ),
            stock: "Fujifilm Velvia 50",
            note: "Diapositive paysage : verts et magentas poussés à l'extrême."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "superia-400", name: "Superia 400",
                exposure: 0.05, temperature: 6100, tint: -0.06,
                saturation: 1.05, contrast: 1.02,
                shadowLift: 0.22, highlightSoftness: 0.25,
                vignette: 0.2, grain: 0.45, halation: 0.14
            ),
            stock: "Fujifilm Superia X-TRA 400",
            note: "Verts froids, grain marqué, le négatif grand public japonais."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "pro-400h", name: "Pro 400H",
                exposure: 0.2, temperature: 6300, tint: -0.04,
                saturation: 0.85, contrast: 0.9,
                shadowLift: 0.42, highlightSoftness: 0.5,
                vignette: 0.08, grain: 0.25, halation: 0.2
            ),
            stock: "Fujifilm Pro 400H",
            note: "Pastel aérien, cyan dans les ombres. Mariages en lumière douce."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "e100", name: "Ektachrome E100",
                exposure: 0.0, temperature: 6400, tint: 0.0,
                saturation: 1.12, contrast: 1.1,
                shadowLift: 0.04, highlightSoftness: 0.1,
                vignette: 0.14, grain: 0.1, halation: 0.05
            ),
            stock: "Kodak Ektachrome E100",
            note: "Diapositive propre et neutre, bleus francs."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "800t", name: "800T",
                exposure: -0.05, temperature: 4200, tint: -0.05,
                saturation: 0.95, contrast: 1.08,
                shadowLift: 0.18, highlightSoftness: 0.18,
                vignette: 0.28, grain: 0.5, halation: 0.75
            ),
            stock: "CineStill 800T",
            note: "Étalonnée tungstène, halation rouge sur les néons. La nuit."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "vision3-250d", name: "Vision3 250D",
                exposure: 0.05, temperature: 6600, tint: -0.02,
                saturation: 0.98, contrast: 0.96,
                shadowLift: 0.3, highlightSoftness: 0.4,
                vignette: 0.12, grain: 0.28, halation: 0.3
            ),
            stock: "Kodak Vision3 250D",
            note: "Négatif cinéma jour : hautes lumières qui roulent, ombres cyan."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "tri-x-400", name: "Tri-X 400",
                exposure: 0.0, temperature: 6500, tint: 0.0,
                saturation: 0.0, contrast: 1.24,
                shadowLift: 0.12, highlightSoftness: 0.15,
                vignette: 0.25, grain: 0.65, halation: 0.0
            ),
            stock: "Kodak Tri-X 400",
            note: "Noir et blanc contrasté, grain franc. Photo de rue."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "hp5", name: "HP5 Plus",
                exposure: 0.1, temperature: 6500, tint: 0.0,
                saturation: 0.0, contrast: 1.05,
                shadowLift: 0.32, highlightSoftness: 0.35,
                vignette: 0.18, grain: 0.55, halation: 0.0
            ),
            stock: "Ilford HP5 Plus 400",
            note: "Noir et blanc plus doux, ombres ouvertes, tolérant."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "polaroid-600", name: "Polaroid 600",
                exposure: 0.25, temperature: 7100, tint: 0.03,
                saturation: 0.8, contrast: 0.82,
                shadowLift: 0.55, highlightSoftness: 0.6,
                vignette: 0.3, grain: 0.4, halation: 0.55
            ),
            stock: "Polaroid 600",
            note: "Contraste écrasé, couleurs laiteuses, halo autour des lampes."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "lomo-lca", name: "Lomo LC-A",
                exposure: -0.15, temperature: 6800, tint: 0.08,
                saturation: 1.25, contrast: 1.18,
                shadowLift: 0.1, highlightSoftness: 0.15,
                vignette: 0.7, grain: 0.42, halation: 0.25
            ),
            stock: "Lomo LC-A",
            note: "Optique bon marché : vignettage massif, couleurs qui claquent."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "vista-200", name: "Vista 200",
                exposure: 0.08, temperature: 7000, tint: 0.04,
                saturation: 1.12, contrast: 1.04,
                shadowLift: 0.22, highlightSoftness: 0.28,
                vignette: 0.18, grain: 0.4, halation: 0.2
            ),
            stock: "Agfa Vista 200",
            note: "Rouges chauds, contraste modéré, rendu populaire des années 90."
        ),
    ]

    // MARK: Émulations mood.camera

    /// Les émulations de mood.camera, retranscrites dans nos réglages.
    ///
    /// mood.camera ne copie pas de pellicule précise : ses 14 émulations sont
    /// des ambiances originales. Ici, chaque entrée vise la même intention
    /// (dominante, contraste, saturation) à partir de la description publiée,
    /// et s'affine à l'œil comme le reste de la bibliothèque.
    public static let moodCamera: [FilmPreset] = [
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-analog", name: "Analog",
                temperature: 6400, tint: -0.12, saturation: 1.15, contrast: 0.92,
                shadowLift: 0.3, highlightSoftness: 0.2, grain: 0.35
            ),
            stock: "mood.camera",
            note: "Rétro : tons verts saturés."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-apollo", name: "Apollo",
                temperature: 7600, tint: 0.25, saturation: 1.25, contrast: 1.05,
                shadowLift: 0.15, highlightSoftness: 0.25, grain: 0.25
            ),
            stock: "mood.camera",
            note: "Roses et rouges intenses pour levers et couchers."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-arizona", name: "Arizona",
                temperature: 7300, tint: 0.05, saturation: 1.3, contrast: 0.86,
                shadowLift: 0.4, highlightSoftness: 0.3, grain: 0.2
            ),
            stock: "mood.camera",
            note: "Faible contraste, couleurs chaudes saturées."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-calypso", name: "Calypso",
                temperature: 7000, tint: 0.02, saturation: 1.35, contrast: 1.08,
                shadowLift: 0.2, highlightSoftness: 0.2, grain: 0.15
            ),
            stock: "mood.camera",
            note: "Été lumineux, bleus et oranges intenses."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-chrome", name: "Chrome",
                temperature: 6800, tint: 0.15, saturation: 1.4, contrast: 1.25,
                shadowLift: 0.05, highlightSoftness: 0.15, grain: 0.2
            ),
            stock: "mood.camera",
            note: "Vibrant et percutant, teinte violette."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-cine", name: "Cine",
                temperature: 7700, tint: -0.08, saturation: 1.15, contrast: 1.3,
                shadowLift: 0.1, highlightSoftness: 0.25, grain: 0.25, halation: 0.2
            ),
            stock: "mood.camera",
            note: "Contraste orange et sarcelle, allure cinéma."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-gold", name: "Gold",
                temperature: 8200, tint: 0.05, saturation: 1.1, contrast: 1.0,
                shadowLift: 0.25, highlightSoftness: 0.3, grain: 0.15
            ),
            stock: "mood.camera",
            note: "Doré, chaud, pour les jours ensoleillés."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-mono", name: "Mono",
                temperature: 6500, saturation: 0, contrast: 1.15,
                shadowLift: 0.1, highlightSoftness: 0.15, grain: 0.3
            ),
            stock: "mood.camera",
            note: "Monochrome équilibré, noir et blanc classique."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-noir", name: "Noir",
                temperature: 5600, saturation: 0, contrast: 1.4,
                shadowLift: 0, highlightSoftness: 0.05, grain: 0.4
            ),
            stock: "mood.camera",
            note: "Monochrome dramatique, sensible aux tons froids."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-nord", name: "Nord",
                temperature: 5200, tint: -0.05, saturation: 0.7, contrast: 0.95,
                shadowLift: 0.25, highlightSoftness: 0.3, grain: 0.2
            ),
            stock: "mood.camera",
            note: "Tons froids et assourdis, pour l'urbain."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-portra", name: "Portra",
                temperature: 6800, tint: 0.05, saturation: 0.85, contrast: 0.9,
                shadowLift: 0.4, highlightSoftness: 0.35, grain: 0.15
            ),
            stock: "mood.camera",
            note: "Pastel doux, carnations chaudes."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-taiga", name: "Taiga",
                temperature: 5400, tint: -0.12, saturation: 0.8, contrast: 1.0,
                shadowLift: 0.2, highlightSoftness: 0.25, grain: 0.2
            ),
            stock: "mood.camera",
            note: "Naturel assourdi, teinte bleu-vert."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-vista", name: "Vista",
                temperature: 5800, tint: -0.05, saturation: 1.3, contrast: 1.05,
                shadowLift: 0.15, highlightSoftness: 0.2, grain: 0.15
            ),
            stock: "mood.camera",
            note: "Verts et bleus vibrants, pour les paysages."
        ),
        FilmPreset(
            preset: AmbiancePreset(
                id: "mc-xenon", name: "Xenon",
                temperature: 4800, tint: -0.03, saturation: 0.9, contrast: 1.35,
                shadowLift: 0, highlightSoftness: 0.15, grain: 0.25, halation: 0.15
            ),
            stock: "mood.camera",
            note: "Contraste fort, tons froids, pour la nuit."
        ),
    ]

    // MARK: Accès

    public static func presets(in group: PresetGroup) -> [FilmPreset] {
        switch group {
        case .ambiances: ambiances
        case .films: films
        case .mine: []
        }
    }

    public static var all: [FilmPreset] { ambiances + films + moodCamera }

    /// Habillage d'une ambiance créée par l'utilisateur.
    ///
    /// Même type que les entrées livrées : la bande de presets, l'en-tête et
    /// le rendu n'ont donc aucune branche spéciale pour les ambiances maison.
    public static func entry(for custom: AmbiancePreset) -> FilmPreset {
        FilmPreset(
            preset: custom,
            stock: "Personnalisée",
            note: "Votre ambiance, réglée à la main."
        )
    }

    /// Le preset sélectionné au lancement : l'image brute, pour juger la caméra.
    public static let initial = ambiances[0]
}
