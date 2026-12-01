import Foundation

/// Le flux de frames d'une session de capture, renouvelable.
///
/// La raison d'être de cette classe est un piège d'`AsyncStream` : dès que la
/// tâche qui l'itère est annulée, le flux est terminé POUR DE TOUJOURS. Le
/// réutiliser après un `stop()` donne une boucle `for await` qui sort
/// immédiatement et ne reçoit plus jamais rien — l'aperçu reste figé sur sa
/// dernière image alors que l'écran croit la caméra en marche.
///
/// D'où le contrat : une session, un flux. `renew()` en ouvre un neuf et
/// termine l'ancien, `stream` rend celui de la session courante.
public final class FrameStream: @unchecked Sendable {
    private let lock = NSLock()
    private var current: AsyncStream<Frame>
    private var continuation: AsyncStream<Frame>.Continuation

    public init() {
        let (stream, continuation) = AsyncStream<Frame>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        self.current = stream
        self.continuation = continuation
    }

    /// Le flux de la session courante. À lire APRÈS `start()`.
    public var stream: AsyncStream<Frame> {
        lock.withLock { current }
    }

    /// Ouvre une session neuve et rend son flux.
    ///
    /// L'ancien est terminé au passage : un consommateur resté branché dessus
    /// doit sortir de sa boucle, pas attendre des frames qui ne viendront plus.
    @discardableResult
    public func renew() -> AsyncStream<Frame> {
        let previous = lock.withLock { () -> AsyncStream<Frame>.Continuation in
            let old = continuation
            let (stream, fresh) = AsyncStream<Frame>.makeStream(
                bufferingPolicy: .bufferingNewest(1)
            )
            current = stream
            continuation = fresh
            return old
        }
        previous.finish()
        return stream
    }

    /// Pousse une frame. Sans effet si le flux a été terminé.
    public func yield(_ frame: Frame) {
        lock.withLock { continuation }.yield(frame)
    }

    /// Termine le flux courant. Un `renew()` reste possible ensuite.
    public func finish() {
        lock.withLock { continuation }.finish()
    }
}
