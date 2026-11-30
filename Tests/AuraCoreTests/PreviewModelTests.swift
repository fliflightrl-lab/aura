import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AuraCore

private func makePNG(size: Int = 64) throws -> URL {
    let space = CGColorSpaceCreateDeviceRGB()
    let context = try #require(CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(CGColor(red: 0.4, green: 0.5, blue: 0.6, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    let image = try #require(context.makeImage())
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("aura-pm-\(UUID().uuidString).png")
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    try #require(CGImageDestinationFinalize(dest))
    return url
}

/// Attend qu'une condition devienne vraie, sans dormir à l'aveugle.
@MainActor
private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
@Test func previewStartsIdleAndPublishesFrames() async throws {
    let url = try makePNG()
    defer { try? FileManager.default.removeItem(at: url) }

    let model = PreviewModel(
        source: try FileFrameSource(url: url, framesPerSecond: 60),
        pipeline: CoreImagePipeline()
    )
    #expect(model.state == .idle)
    #expect(model.latestFrame == nil)

    model.start()
    #expect(model.state == .running)

    let got = await waitUntil { model.framesRendered >= 3 }
    model.stop()

    #expect(got)
    #expect(model.latestFrame != nil)
    #expect(model.latestFrame?.width == 64)
}

@MainActor
@Test func stopReturnsToIdleAndHaltsRendering() async throws {
    let url = try makePNG()
    defer { try? FileManager.default.removeItem(at: url) }

    let model = PreviewModel(
        source: try FileFrameSource(url: url, framesPerSecond: 120),
        pipeline: CoreImagePipeline()
    )
    model.start()
    _ = await waitUntil { model.framesRendered >= 2 }
    model.stop()
    #expect(model.state == .idle)

    // Laisse le temps aux frames déjà en vol de se terminer, puis vérifie
    // que le compteur ne bouge plus.
    try await Task.sleep(for: .milliseconds(200))
    let settled = model.framesRendered
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.framesRendered == settled)
}

@MainActor
@Test func startIsIdempotent() async throws {
    let url = try makePNG()
    defer { try? FileManager.default.removeItem(at: url) }

    let model = PreviewModel(
        source: try FileFrameSource(url: url, framesPerSecond: 60),
        pipeline: CoreImagePipeline()
    )
    model.start()
    model.start()   // second appel : ne doit pas lancer une deuxième boucle
    #expect(model.state == .running)
    _ = await waitUntil { model.framesRendered >= 1 }
    model.stop()
}

@MainActor
@Test func pipelineFailureSurfacesAsFailedState() async throws {
    struct Boom: RenderPipeline {
        func render(_ frame: Frame) async throws -> Frame {
            throw FrameSourceError.configurationFailed("boom")
        }
    }
    let url = try makePNG()
    defer { try? FileManager.default.removeItem(at: url) }

    let model = PreviewModel(
        source: try FileFrameSource(url: url, framesPerSecond: 60),
        pipeline: Boom()
    )
    model.start()
    let failed = await waitUntil {
        if case .failed = model.state { return true }
        return false
    }
    model.stop()
    #expect(failed)
}