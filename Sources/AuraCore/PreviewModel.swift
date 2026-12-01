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
    @ObservationIgnored private let stallTimeout: Duration?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Dernier arrêt de source en cours : le prochain démarrage l'attend.
    ///
    /// Cycle de vie SÉRIALISÉ : sans ça, un `stop()` suivi d'un `start()`
    /// (retour au premier plan) lançait deux tâches non ordonnées, et l'arrêt
    /// tardif coupait la session que le démarrage venait de lancer. L'image
    /// restait figée alors que l'écran se croyait « en marche ».
    @ObservationIgnored private var teardown: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?

    /// - Parameter stallTimeout: si, une fois l'image apparue, plus aucune
    ///   frame n'arrive pendant cette durée, la source est relancée. C'est le
    ///   filet d'une session que iOS a suspendue sans prévenir. `nil` coupe la
    ///   surveillance (tests).
    public init(
        source: any FrameSource,
        pipeline: any RenderPipeline,
        stallTimeout: Duration? = nil
    ) {
        self.source = source
        self.pipeline = pipeline
        self.stallTimeout = stallTimeout
    }

    /// Démarre la source et la boucle de rendu. Idempotent.
    public func start() {
        guard task == nil else { return }
        state = .running

        let source = self.source
        let pipeline = self.pipeline
        let previousStop = teardown

        task = Task { [weak self] in
            // Un arrêt encore en cours doit finir AVANT qu'on redémarre.
            await previousStop?.value
            // Annulé pendant l'attente (stop() juste après start()) : ne pas
            // démarrer une session que plus personne ne consomme.
            if Task.isCancelled { return }

            do {
                try await source.start()
                for await frame in source.frames {
                    if Task.isCancelled { break }
                    // Une frame en retard est abandonnée par le flux
                    // (bufferingNewest(1)) : on ne rend jamais du passé.
                    self?.rawFrame = frame
                    let begin = DispatchTime.now().uptimeNanoseconds
                    let rendered = try await pipeline.render(frame)
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000
                    self?.publish(rendered, milliseconds: elapsed)
                }
            } catch is CancellationError {
                // Arrêt volontaire : pas une erreur.
            } catch {
                // Une tâche annulée n'a plus la parole : elle écraserait
                // l'état de la tâche qui l'a remplacée.
                if !Task.isCancelled { self?.fail(error) }
            }
        }
        startWatchdog()
    }

    /// Arrête la boucle et la source. Idempotent.
    public func stop() {
        watchdog?.cancel()
        watchdog = nil

        let running = task
        running?.cancel()
        task = nil

        let source = self.source
        let previousStop = teardown
        teardown = Task {
            await previousStop?.value
            // La boucle doit être sortie avant que la source ne s'arrête.
            await running?.value
            await source.stop()
        }
        if case .running = state { state = .idle }
    }

    /// Arrêt complet puis démarrage, dans cet ordre garanti.
    ///
    /// Repartir d'une session neuve est plus fiable que d'espérer que
    /// l'ancienne n'a pas été suspendue.
    public func restart() {
        stop()
        start()
    }

    private func startWatchdog() {
        watchdog?.cancel()
        guard let stallTimeout else { return }

        watchdog = Task { [weak self] in
            var last = -1
            while !Task.isCancelled {
                try? await Task.sleep(for: stallTimeout)
                guard !Task.isCancelled, let self else { return }
                guard case .running = self.state else { continue }
                // `> 0` : tant qu'aucune image n'est apparue (fenêtre
                // d'autorisation caméra ouverte), il n'y a rien à relancer.
                if self.framesRendered > 0, self.framesRendered == last {
                    self.restart()
                    return
                }
                last = self.framesRendered
            }
        }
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