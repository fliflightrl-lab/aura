import CoreVideo
import Foundation
import Observation

/// Modèle de l'aperçu live : consomme une `FrameSource`, applique le preset
/// courant via un `RenderPipeline`, publie la dernière frame rendue.
///
/// Découpage des responsabilités (cf. skill photokit) :
/// - la SESSION caméra vit dans `CameraSource`, jamais dans la vue ;
/// - ce modèle ne fait que consommer le flux et publier un résultat ;
/// - la vue Metal ne fait que dessiner `latestFrame`.
///
/// `@MainActor` : `latestFrame` est lu par SwiftUI. Le rendu GPU, lui, ne
/// s'exécute pas sur le main actor : `pipeline.render` est `async` et le
/// travail Core Image part sur le GPU.
@MainActor
@Observable
public final class PreviewModel {
    public private(set) var latestFrame: Frame?
    /// Dernière frame telle que la caméra l'a livrée, avant tout filtre.
    ///
    /// L'éditeur d'ambiance en fait un arrêt sur image : partir de l'image
    /// déjà filtrée appliquerait le preset deux fois.
    public private(set) var rawFrame: Frame?
    public private(set) var state: State = .idle
    public private(set) var framesRendered = 0
    /// Coût moyen du rendu d'une frame, en millisecondes.
    ///
    /// C'est la seule mesure qui dit si le grain et la halation tiennent la
    /// cadence sur l'A15 : aucun simulateur ne peut la donner. Elle alimente
    /// le compteur affiché dans l'aperçu.
    public private(set) var millisecondsPerFrame: Double = 0

    public enum State: Equatable, Sendable {
        case idle
        case running
        case failed(String)
    }

    @ObservationIgnored private let source: any FrameSource
    @ObservationIgnored private let pipeline: any RenderPipeline
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(source: any FrameSource, pipeline: any RenderPipeline) {
        self.source = source
        self.pipeline = pipeline
    }

    /// Démarre la source et la boucle de rendu. Idempotent.
    public func start() {
        guard task == nil else { return }
        state = .running

        let source = self.source
        let pipeline = self.pipeline

        task = Task { [weak self] in
            do {
                try await source.start()
                for await frame in source.frames {
                    if Task.isCancelled { break }
                    // Une frame en retard est abandonnée par le flux
                    // (bufferingNewest(1)) : on ne rend jamais du passé.
                    self?.rawFrame = frame
                    let start = DispatchTime.now().uptimeNanoseconds
                    let rendered = try await pipeline.render(frame)
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    self?.publish(rendered, milliseconds: elapsed)
                }
            } catch is CancellationError {
                // Arrêt volontaire : pas une erreur.
            } catch {
                self?.fail(error)
            }
        }
    }

    /// Arrête la boucle et la source. Idempotent.
    public func stop() {
        task?.cancel()
        task = nil
        let source = self.source
        Task { await source.stop() }
        if case .running = state { state = .idle }
    }

    private func publish(_ frame: Frame, milliseconds: Double) {
        latestFrame = frame
        framesRendered += 1
        // Moyenne glissante : une frame isolée à 40 ms ne doit pas faire
        // clignoter le compteur sous les yeux de l'utilisateur.
        millisecondsPerFrame = millisecondsPerFrame == 0
            ? milliseconds
            : millisecondsPerFrame * 0.85 + milliseconds * 0.15
    }

    private func fail(_ error: Error) {
        task = nil
        state = .failed(String(describing: error))
    }
}