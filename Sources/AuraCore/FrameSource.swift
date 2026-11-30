import Foundation

/// Seam critique du projet.
///
/// La CI (GitHub Actions) n'a pas de caméra, et le simulateur iOS non plus.
/// Toute la pipeline de rendu doit donc accepter une source de frames
/// interchangeable : capteur live en production, fichier image/vidéo en test.
///
/// Sans ce seam dès le premier jour, l'ajouter plus tard revient à réécrire
/// la gestion des timestamps, de l'orientation, du backpressure et de la fin
/// de flux. Voir docs/CONSTRAINTS.md.
public protocol FrameSource: AnyObject, Sendable {
    /// Démarre la production de frames.
    func start() async throws

    /// Arrête la production et libère les ressources.
    func stop() async
}

/// Une frame unique, déjà orientée, prête pour le rendu.
public struct Frame: Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixelData: Data

    public init(width: Int, height: Int, bytesPerRow: Int, pixelData: Data) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixelData = pixelData
    }
}

/// Pipeline de rendu d'ambiance.
///
/// TODO (session Opus) : trancher Core Image vs Metal shader custom,
/// le format de travail (RGBA8 vs RGBA16F) et le budget mémoire.
/// Contrainte mesurée : 12 MP en RGBA16F = 93 Mo par buffer,
/// soit 372 Mo pour 4 passes. L'iPhone 14 a 6 Go.
public protocol RenderPipeline: Sendable {
    func render(_ frame: Frame) async throws -> Frame
}