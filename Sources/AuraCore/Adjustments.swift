import Foundation

/// Un réglage de l'ambiance, décrit comme une donnée.
///
/// L'éditeur n'a pas dix curseurs écrits à la main : il parcourt ce catalogue.
/// Ajouter un réglage à l'app, c'est ajouter une ligne ici — la plage, le
/// libellé et le format d'affichage ne vivent qu'à un endroit, et se testent
/// sans écran.
public struct AdjustmentSpec: Identifiable, Sendable {
    public enum Section: String, CaseIterable, Sendable {
        case light = "Lumière"
        case color = "Couleur"
        case texture = "Texture"
    }

    public let id: String
    public let title: String
    public let section: Section
    public let range: ClosedRange<Double>
    /// Valeur qui ne change rien à l'image.
    public let neutral: Double
    let keyPath: WritableKeyPath<AmbiancePreset, Double>
    let format: @Sendable (Double) -> String

    public init(
        id: String,
        title: String,
        section: Section,
        range: ClosedRange<Double>,
        neutral: Double,
        keyPath: WritableKeyPath<AmbiancePreset, Double>,
        format: @escaping @Sendable (Double) -> String
    ) {
        self.id = id
        self.title = title
        self.section = section
        self.range = range
        self.neutral = neutral
        self.keyPath = keyPath
        self.format = format
    }

    public func value(in preset: AmbiancePreset) -> Double { preset[keyPath: keyPath] }

    public func display(_ value: Double) -> String { format(value) }

    /// Écrit la valeur bornée dans le preset.
    ///
    /// Une valeur non finie ne passe pas : elle retombe sur le neutre, comme
    /// `AmbiancePreset.clamped()` — un curseur ne doit jamais envoyer de NaN au GPU.
    public func apply(_ value: Double, to preset: inout AmbiancePreset) {
        guard value.isFinite else {
            preset[keyPath: keyPath] = neutral
            return
        }
        preset[keyPath: keyPath] = min(max(value, range.lowerBound), range.upperBound)
    }

    public func reset(_ preset: inout AmbiancePreset) {
        preset[keyPath: keyPath] = neutral
    }

    /// Vrai si le réglage s'écarte du neutre : sert à marquer les curseurs
    /// « touchés » pour retrouver d'un coup d'œil ce qui a été modifié.
    public func isModified(in preset: AmbiancePreset) -> Bool {
        abs(value(in: preset) - neutral) > 1e-9
    }
}

/// Les dix réglages de l'ambiance, dans l'ordre où on les cherche.
public enum Adjustments {
    private static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

    public static let all: [AdjustmentSpec] = [
        AdjustmentSpec(
            id: "exposure", title: "Exposition", section: .light,
            range: -2...2, neutral: 0, keyPath: \.exposure,
            format: { String(format: "%+.2f", $0) }
        ),
        AdjustmentSpec(
            id: "contrast", title: "Contraste", section: .light,
            range: 0.5...1.5, neutral: 1, keyPath: \.contrast,
            format: { String(format: "%.2f", $0) }
        ),
        AdjustmentSpec(
            id: "shadowLift", title: "Ombres", section: .light,
            range: 0...1, neutral: 0, keyPath: \.shadowLift,
            format: percent
        ),
        AdjustmentSpec(
            id: "highlightSoftness", title: "Hautes lumières", section: .light,
            range: 0...1, neutral: 0, keyPath: \.highlightSoftness,
            format: percent
        ),
        AdjustmentSpec(
            id: "temperature", title: "Température", section: .color,
            range: 2500...9000, neutral: 6500, keyPath: \.temperature,
            format: { "\(Int($0.rounded())) K" }
        ),
        AdjustmentSpec(
            id: "tint", title: "Teinte", section: .color,
            range: -1...1, neutral: 0, keyPath: \.tint,
            format: { String(format: "%+.2f", $0) }
        ),
        AdjustmentSpec(
            id: "saturation", title: "Saturation", section: .color,
            range: 0...2, neutral: 1, keyPath: \.saturation,
            format: { String(format: "%.2f", $0) }
        ),
        AdjustmentSpec(
            id: "vignette", title: "Vignettage", section: .texture,
            range: 0...1, neutral: 0, keyPath: \.vignette,
            format: percent
        ),
        AdjustmentSpec(
            id: "grain", title: "Grain", section: .texture,
            range: 0...1, neutral: 0, keyPath: \.grain,
            format: percent
        ),
        AdjustmentSpec(
            id: "halation", title: "Halation", section: .texture,
            range: 0...1, neutral: 0, keyPath: \.halation,
            format: percent
        ),
    ]

    public static func specs(in section: AdjustmentSpec.Section) -> [AdjustmentSpec] {
        all.filter { $0.section == section }
    }

    /// Nombre de réglages qui s'écartent du neutre.
    public static func modifiedCount(in preset: AmbiancePreset) -> Int {
        all.filter { $0.isModified(in: preset) }.count
    }

    /// Remet tous les réglages au neutre, en gardant l'identité du preset.
    public static func reset(_ preset: AmbiancePreset) -> AmbiancePreset {
        var result = preset
        for spec in all { spec.reset(&result) }
        return result
    }
}
