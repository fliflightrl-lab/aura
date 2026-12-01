import CoreGraphics

/// Bornes du zoom numérique.
///
/// Le capteur annonce parfois un facteur maximal à trois chiffres : c'est du
/// découpage de pixels déguisé. On plafonne volontairement — au-delà, l'image
/// n'est plus une photo, c'est une loupe.
public enum Zoom {
    /// Plafond qu'on s'autorise, quel que soit le matériel.
    public static let limit: CGFloat = 6

    /// Ramène un facteur demandé dans ce que l'appareil sait faire, et dans ce
    /// qu'on accepte de montrer.
    ///
    /// Une valeur non finie (geste qui part en vrille, division par zéro)
    /// retombe sur 1 : jamais de zoom invalide ne doit atteindre le capteur.
    /// Un maximum inconnu retombe aussi sur 1 — on ne devine pas un plafond
    /// qu'on ne peut pas vérifier, et une affectation hors bornes lève une
    /// exception Objective-C côté `AVCaptureDevice`.
    public static func clamped(_ factor: CGFloat, maxAvailable: CGFloat) -> CGFloat {
        guard factor.isFinite else { return 1 }
        let ceiling = max(1, min(maxAvailable.isFinite ? maxAvailable : 1, limit))
        return min(max(factor, 1), ceiling)
    }

    /// Libellé du facteur, façon appareil photo : `1,0×`.
    public static func label(_ factor: CGFloat) -> String {
        String(format: "%.1f×", Double(factor))
    }
}
