import CoreVideo
import Foundation

/// Seam critique du projet.
///
/// La CI (GitHub Actions) n'a pas de caméra, et le simulateur iOS non plus.
/// Toute la pipeline de rendu consomme donc une source de frames
/// interchangeable : capteur live en production, fichier image en test.
///
/// Les frames restent des `CVPixelBuffer` (côté GPU) de bout en bout :
/// aucune copie vers la RAM entre la capture et le rendu Core Image.
public protocol FrameSource: AnyObject, Sendable {
    /// Flux de frames. Se termine quand la source est arrêtée.
    var frames: AsyncStream<Frame> { get }

    /// Démarre la production de frames.
    func start() async throws

    /// Arrête la production et termine le flux `frames`.
    func stop() async
}

/// Une frame prête pour le rendu.
///
/// `@unchecked Sendable` : un `CVPixelBuffer` n'est pas déclaré `Sendable`
/// par Apple, mais il est thread-safe en lecture. Par contrat, une `Frame`
/// n'est JAMAIS modifiée après sa création : le rendu écrit dans un autre
/// buffer, jamais dans celui-ci.
public struct Frame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    /// Horodatage de présentation en secondes (horloge de la source).
    public let timestamp: Double

    public init(pixelBuffer: CVPixelBuffer, timestamp: Double) {
        self.pixelBuffer = pixelBuffer
        self.timestamp = timestamp
    }

    public var width: Int { CVPixelBufferGetWidth(pixelBuffer) }
    public var height: Int { CVPixelBufferGetHeight(pixelBuffer) }
}

public enum FrameSourceError: Error, Sendable {
    case cameraUnavailable
    case permissionDenied
    case configurationFailed(String)
    case decodeFailed(String)
    /// La session a refusé la sortie photo : l'aperçu marche, pas le déclencheur.
    case captureUnavailable
    case captureFailed(String)
}