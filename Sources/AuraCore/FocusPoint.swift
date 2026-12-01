import CoreGraphics

/// Conversion d'un appui dans l'aperçu en point d'intérêt pour la caméra.
///
/// L'aperçu est en portrait, mais le capteur livre une image paysage que la
/// connexion tourne de 90° dans le sens horaire (`videoRotationAngle = 90`).
/// Un point `(u, v)` de l'aperçu correspond donc à `(v, 1 - u)` dans le repère
/// du capteur : sans cette conversion, on ferait le point sur le côté opposé de
/// la scène — et le défaut serait invisible en photo de test, puisque
/// l'autofocus continu corrige à peu près tout.
///
/// Fonction pure, testée : c'est la seule partie de la mise au point qui se
/// vérifie sans appareil. Le reste (le matériel accepte-t-il ce mode ?) ne se
/// voit que sur l'iPhone.
public enum FocusPoint {
    /// Point normalisé `[0, 1]` du repère capteur, à partir d'un point
    /// normalisé du repère d'aperçu.
    ///
    /// Les valeurs hors bornes sont ramenées dans le cadre plutôt que rejetées :
    /// un appui sur le bord arrondi de l'aperçu doit rester un appui valide.
    public static func devicePoint(fromPreview point: CGPoint) -> CGPoint {
        let u = min(max(point.x, 0), 1)
        let v = min(max(point.y, 0), 1)
        return CGPoint(x: v, y: 1 - u)
    }
}
