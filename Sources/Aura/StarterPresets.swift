import AuraCore
import Foundation

/// Presets de départ. Volontairement peu nombreux et marqués : le but est de
/// juger la chaîne sur l'iPhone, pas de finaliser la bibliothèque (Phase 3).
/// Chaque valeur est un point de départ à ajuster à l'œil.
enum StarterPresets {
    static let all: [AmbiancePreset] = [
        .identity,

        AmbiancePreset(
            id: "brume", name: "Brume",
            exposure: 0.25, temperature: 5600, tint: 0.05,
            saturation: 0.82, contrast: 0.92,
            shadowLift: 0.45, highlightSoftness: 0.35, vignette: 0.2
        ),

        AmbiancePreset(
            id: "braise", name: "Braise",
            exposure: -0.1, temperature: 7600, tint: 0.1,
            saturation: 1.15, contrast: 1.12,
            shadowLift: 0.15, highlightSoftness: 0.2, vignette: 0.4
        ),

        AmbiancePreset(
            id: "aube", name: "Aube",
            exposure: 0.35, temperature: 6000, tint: -0.08,
            saturation: 0.9, contrast: 0.95,
            shadowLift: 0.3, highlightSoftness: 0.5, vignette: 0.15
        ),

        AmbiancePreset(
            id: "nuit", name: "Nuit",
            exposure: -0.4, temperature: 5000, tint: 0.0,
            saturation: 0.75, contrast: 1.25,
            shadowLift: 0.2, highlightSoftness: 0.1, vignette: 0.55
        ),
    ]
}