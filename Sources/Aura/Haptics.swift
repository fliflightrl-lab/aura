import UIKit

/// Retour haptique, centralisé.
///
/// Un seul endroit décide de la force de chaque action : sans lui, chaque vue
/// invoque `UIImpactFeedbackGenerator` à sa manière, et l'app finit avec des
/// vibrations incohérentes. iOS 26 expose aussi `.sensoryFeedback(_:_:)` sur
/// les vues, mais un appel direct couvre les gestes qui ne sont pas des
/// boutons (déclencheur, maintien, décompte).
enum Haptics {
    /// Sélection légère : cycle d'un réglage, appui sur un bouton.
    static func select() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Confirmation nette : photo prise, mode changé, bascule de caméra.
    static func confirm() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Point dur : mise au point, début/fin d'enregistrement.
    static func rigid() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }

    /// Erreur : action refusée.
    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    /// Succès : enregistrement terminé, ambiance sauvegardée.
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
