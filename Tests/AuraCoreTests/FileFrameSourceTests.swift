import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AuraCore

/// Écrit un PNG de test (dégradé horizontal) et renvoie son URL.
/// Aucune fixture binaire dans le dépôt : l'image est générée à la volée.
private func makeTestPNG(width: Int, height: Int) throws -> URL {
    let space = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: space, bitmapInfo: info
    ))
    // Gauche = noir, droite = blanc.
    let colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 1, alpha: 1)] as CFArray
    let gradient = try #require(CGGradient(colorsSpace: space, colors: colors, locations: nil))
    context.drawLinearGradient(
        gradient,
        start: .zero, end: CGPoint(x: width, y: 0), options: []
    )
    let image = try #require(context.makeImage())

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("aura-test-\(UUID().uuidString).png")
    let destination = try #require(CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil
    ))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return url
}

@Test func fileSourceEmitsFramesWithCorrectGeometry() async throws {
    let url = try makeTestPNG(width: 640, height: 360)
    defer { try? FileManager.default.removeItem(at: url) }

    let source = try FileFrameSource(url: url, framesPerSecond: 60)
    try await source.start()

    var received: Frame?
    for await frame in source.frames {
        received = frame
        break
    }
    await source.stop()

    let frame = try #require(received)
    #expect(frame.width == 640)
    #expect(frame.height == 360)
}

@Test func fileSourcePreservesPixelContent() async throws {
    let url = try makeTestPNG(width: 256, height: 64)
    defer { try? FileManager.default.removeItem(at: url) }

    let source = try FileFrameSource(url: url, framesPerSecond: 60)
    try await source.start()
    var received: Frame?
    for await frame in source.frames { received = frame; break }
    await source.stop()

    let buffer = try #require(received).pixelBuffer
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

    let base = try #require(CVPixelBufferGetBaseAddress(buffer))
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let row = base.advanced(by: 32 * stride).assumingMemoryBound(to: UInt8.self)

    // BGRA : le canal bleu est à l'octet 0 de chaque pixel.
    let left = Int(row[2 * 4])        // x = 2   → quasi noir
    let right = Int(row[253 * 4])     // x = 253 → quasi blanc
    #expect(left < 20)
    #expect(right > 235)
}

@Test func fileSourceRejectsMissingFile() {
    let missing = URL(fileURLWithPath: "/nonexistent/aura-\(UUID().uuidString).png")
    #expect(throws: FrameSourceError.self) {
        _ = try FileFrameSource(url: missing)
    }
}

@Test func streamFinishesAfterStop() async throws {
    let url = try makeTestPNG(width: 64, height: 64)
    defer { try? FileManager.default.removeItem(at: url) }

    let source = try FileFrameSource(url: url, framesPerSecond: 120)
    try await source.start()
    await source.stop()

    // Après stop(), la boucle for-await doit se terminer d'elle-même.
    var count = 0
    for await _ in source.frames {
        count += 1
        if count > 1000 { break }   // garde-fou anti-boucle infinie
    }
    #expect(count <= 1000)
}