import CoreVideo
import Foundation
import Testing
@testable import AuraCore

/// Source factice qui se comporte comme `CameraSource` sur le point qui
/// comptait pour le gel : son arrêt est LENT, et elle se laisse redémarrer.
///
/// Elle journalise chaque appel : c'est l'ORDRE des appels qui prouve (ou non)
/// qu'un arrêt tardif ne peut plus couper une session fraîchement relancée.
private final class RestartableSource: FrameSource, @unchecked Sendable {
    let frames: AsyncStream<Frame>
    private let continuation: AsyncStream<Frame>.Continuation
    private let lock = NSLock()
    private var _events: [String] = []
    private var emitter: Task<Void, Never>?
    private let stopDelay: Duration
    private let silentAfter: Int?

    /// - Parameters:
    ///   - stopDelay: durée de l'arrêt, pour ouvrir la fenêtre de course.
    ///   - silentAfter: nombre de frames émises avant de se taire (session
    ///     suspendue par iOS sans prévenir).
    init(stopDelay: Duration = .milliseconds(120), silentAfter: Int? = nil) {
        let (stream, continuation) = AsyncStream<Frame>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        self.frames = stream
        self.continuation = continuation
        self.stopDelay = stopDelay
        self.silentAfter = silentAfter
    }

    var events: [String] { lock.withLock { _events } }
    var startCount: Int { events.filter { $0 == "start" }.count }

    private func log(_ event: String) { lock.withLock { _events.append(event) } }

    func start() async throws {
        log("start")
        let buffer = try PixelBufferFactory.make(width: 32, height: 32)
        let limit = silentAfter
        emitter?.cancel()
        emitter = Task.detached { [continuation] in
            var sent = 0
            while !Task.isCancelled {
                if let limit, sent >= limit {
                    try? await Task.sleep(for: .milliseconds(10))
                    continue
                }
                continuation.yield(Frame(pixelBuffer: buffer, timestamp: Double(sent)))
                sent += 1
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func stop() async {
        // Lent exprès : c'est dans cet intervalle que l'ancien code laissait
        // un `start()` s'intercaler.
        try? await Task.sleep(for: stopDelay)
        emitter?.cancel()
        emitter = nil
        log("stop")
    }
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Le gel au retour dans l'app : `stop()` puis `start()` en rafale.
@Suite("Reprise de l'aperçu")
@MainActor
struct PreviewResumeTests {
    @Test("stop() puis start() : l'arrêt finit AVANT le redémarrage")
    func stopThenStartIsOrdered() async throws {
        let source = RestartableSource()
        let model = PreviewModel(source: source, pipeline: CoreImagePipeline())

        model.start()
        let first = await waitUntil { model.framesRendered >= 2 }
        #expect(first)

        // Le scénario réel : quitter l'app, y revenir aussitôt.
        model.stop()
        model.start()

        let resumed = await waitUntil { source.startCount >= 2 }
        #expect(resumed)
        model.stop()
        _ = await waitUntil { source.events.last == "stop" }

        // L'ordre, et rien d'autre : start, stop, start, (stop final).
        // Si le second start passait AVANT le premier stop, l'arrêt tardif
        // coupait la session neuve — l'image restait figée.
        let events = source.events
        #expect(Array(events.prefix(3)) == ["start", "stop", "start"])
    }

    @Test("Après stop() puis start(), de nouvelles images arrivent")
    func framesFlowAfterResume() async throws {
        let source = RestartableSource()
        let model = PreviewModel(source: source, pipeline: CoreImagePipeline())

        model.start()
        _ = await waitUntil { model.framesRendered >= 2 }

        model.stop()
        model.start()

        let before = model.framesRendered
        let flowing = await waitUntil { model.framesRendered >= before + 3 }
        model.stop()

        #expect(flowing)
        #expect(model.state == .idle)
    }

    @Test("start() immédiatement suivi de stop() ne laisse pas de session ouverte")
    func quickStartStopLeavesNothingRunning() async throws {
        let source = RestartableSource()
        let model = PreviewModel(source: source, pipeline: CoreImagePipeline())

        model.start()
        model.stop()

        // Le démarrage annulé ne doit pas avoir ouvert de session que
        // personne ne consomme, ni avoir laissé le dernier mot à un start.
        _ = await waitUntil(timeout: .seconds(2)) { source.events.last == "stop" }
        try await Task.sleep(for: .milliseconds(300))
        #expect(source.events.last != "start")
    }

    @Test("Un flux qui se tait est relancé par la surveillance")
    func watchdogRestartsAStalledSource() async throws {
        // 3 images puis le silence : la session a été suspendue sans prévenir.
        let source = RestartableSource(stopDelay: .milliseconds(10), silentAfter: 3)
        let model = PreviewModel(
            source: source,
            pipeline: CoreImagePipeline(),
            stallTimeout: .milliseconds(150)
        )

        model.start()
        let restarted = await waitUntil(timeout: .seconds(6)) { source.startCount >= 2 }
        model.stop()

        #expect(restarted)
    }

    @Test("Sans image encore apparue, la surveillance ne relance rien")
    func watchdogWaitsForTheFirstFrame() async throws {
        // Fenêtre d'autorisation caméra ouverte : aucune image, et c'est normal.
        final class Silent: FrameSource, @unchecked Sendable {
            let frames: AsyncStream<Frame>
            private let lock = NSLock()
            private var starts = 0
            init() {
                frames = AsyncStream<Frame>.makeStream().stream
            }
            var startCount: Int { lock.withLock { starts } }
            func start() async throws { lock.withLock { starts += 1 } }
            func stop() async {}
        }
        let source = Silent()
        let model = PreviewModel(
            source: source,
            pipeline: CoreImagePipeline(),
            stallTimeout: .milliseconds(80)
        )

        model.start()
        try await Task.sleep(for: .milliseconds(500))
        model.stop()

        #expect(source.startCount == 1)
    }
}
