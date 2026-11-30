import CoreVideo
import Foundation

/// Pipeline de rendu d'ambiance.
///
/// Contrat : lit `frame`, écrit dans un NOUVEAU buffer, ne modifie jamais
/// l'entrée. C'est ce qui rend `Frame` sûre à partager entre tâches.
///
/// Choix d'architecture : Core Image pour les corrections de base, un seul
/// kernel Metal pour le grain et la halation. La même chaîne sert à l'aperçu
/// live (1080p) et à la capture finale (12 MP).
public protocol RenderPipeline: Sendable {
    func render(_ frame: Frame) async throws -> Frame
}