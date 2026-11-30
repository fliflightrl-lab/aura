import CoreGraphics
import Foundation

/// Un preset d'ambiance : une description pure des réglages, sans aucun code
/// de rendu. Valeur `Codable`/`Sendable`/`Equatable`, donc sérialisable,
/// partageable et testable sans GPU.
///
/// Chaque réglage est borné et `identity` (neutre) : un preset vide ne change
/// pas l'image. C'est ce qui permet de tester que le rendu "ne casse rien".
public struct AmbiancePreset: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String

    // MARK: Exposition et couleur
    /// Exposition en EV, [-2, +2]. 0 = neutre.
    public var exposure: Double
    /// Température en kelvins, [2500, 9000]. 6500 = neutre.
    public var temperature: Double
    /// Teinte vert/magenta, [-1, +1]. 0 = neutre.
    public var tint: Double
    /// Saturation, [0, 2]. 1 = neutre.
    public var saturation: Double

    // MARK: Tonalité
    /// Contraste, [0.5, 1.5]. 1 = neutre.
    public var contrast: Double
    /// Ombres relevées, [0, 1]. 0 = neutre.
    public var shadowLift: Double
    /// Hautes lumières adoucies, [0, 1]. 0 = neutre.
    public var highlightSoftness: Double

    // MARK: Atmosphère
    /// Vignettage, [0, 1]. 0 = aucun.
    public var vignette: Double
    /// Grain filmique, [0, 1]. 0 = aucun.
    public var grain: Double
    /// Halation (halo chaud autour des hautes lumières), [0, 1]. 0 = aucune.
    public var halation: Double

    public init(
        id: String, name: String,
        exposure: Double = 0, temperature: Double = 6500, tint: Double = 0,
        saturation: Double = 1, contrast: Double = 1,
        shadowLift: Double = 0, highlightSoftness: Double = 0,
        vignette: Double = 0, grain: Double = 0, halation: Double = 0
    ) {
        self.id = id
        self.name = name
        self.exposure = exposure
        self.temperature = temperature
        self.tint = tint
        self.saturation = saturation
        self.contrast = contrast
        self.shadowLift = shadowLift
        self.highlightSoftness = highlightSoftness
        self.vignette = vignette
        self.grain = grain
        self.halation = halation
    }

    /// Preset neutre : appliqué, il ne doit rien changer à l'image.
    public static let identity = AmbiancePreset(id: "identity", name: "Original")

    /// Ramène chaque réglage dans sa plage valide. Un preset importé ou saisi
    /// à la main ne peut ainsi jamais produire un rendu hors bornes.
    public func clamped() -> AmbiancePreset {
        var p = self
        p.exposure = exposure.clamped(to: -2...2, neutral: 0)
        p.temperature = temperature.clamped(to: 2500...9000, neutral: 6500)
        p.tint = tint.clamped(to: -1...1, neutral: 0)
        p.saturation = saturation.clamped(to: 0...2, neutral: 1)
        p.contrast = contrast.clamped(to: 0.5...1.5, neutral: 1)
        p.shadowLift = shadowLift.clamped(to: 0...1, neutral: 0)
        p.highlightSoftness = highlightSoftness.clamped(to: 0...1, neutral: 0)
        p.vignette = vignette.clamped(to: 0...1, neutral: 0)
        p.grain = grain.clamped(to: 0...1, neutral: 0)
        p.halation = halation.clamped(to: 0...1, neutral: 0)
        return p
    }

    /// Vrai si le preset ne modifie rien (après bornage).
    public var isIdentity: Bool { clamped().sameSettings(as: .identity) }

    private func sameSettings(as other: AmbiancePreset) -> Bool {
        exposure == other.exposure && temperature == other.temperature
            && tint == other.tint && saturation == other.saturation
            && contrast == other.contrast && shadowLift == other.shadowLift
            && highlightSoftness == other.highlightSoftness
            && vignette == other.vignette && grain == other.grain
            && halation == other.halation
    }
}

extension Double {
    /// Borne la valeur dans `range`. Une valeur non finie (NaN, ±inf) ne doit
    /// jamais atteindre le GPU : elle retombe sur la valeur neutre du réglage,
    /// pas sur le milieu de la plage (qui n'est pas neutre pour la température
    /// ou les curseurs à zéro).
    fileprivate func clamped(to range: ClosedRange<Double>, neutral: Double) -> Double {
        guard isFinite else { return neutral }
        return min(max(self, range.lowerBound), range.upperBound)
    }
}