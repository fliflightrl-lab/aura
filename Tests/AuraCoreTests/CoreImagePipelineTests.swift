import CoreVideo
import Foundation
import Testing
@testable import AuraCore

/// Buffer BGRA uni, rempli d'une couleur sRGB donnée (0...255).
private func solidBuffer(r: UInt8, g: UInt8, b: UInt8, size: Int = 64) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attributes: [CFString: Any] = [
        kCVPixelBufferMetalCompatibilityKey: true,
        kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
    ]
    CVPixelBufferCreate(
        kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
        attributes as CFDictionary, &buffer
    )
    let pb = try #require(buffer)
    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    let base = try #require(CVPixelBufferGetBaseAddress(pb)).assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(pb)
    for y in 0..<size {
        for x in 0..<size {
            let p = base + y * stride + x * 4
            p[0] = b; p[1] = g; p[2] = r; p[3] = 255   // BGRA
        }
    }
    return pb
}

/// Pixel central en (r, g, b).
private func centerPixel(_ buffer: CVPixelBuffer) throws -> (r: Int, g: Int, b: Int) {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let x = CVPixelBufferGetWidth(buffer) / 2
    let y = CVPixelBufferGetHeight(buffer) / 2
    let p = base + y * stride + x * 4
    return (Int(p[2]), Int(p[1]), Int(p[0]))
}

private func luminance(_ c: (r: Int, g: Int, b: Int)) -> Double {
    0.2126 * Double(c.r) + 0.7152 * Double(c.g) + 0.0722 * Double(c.b)
}

@Test func identityPresetLeavesPixelsUntouched() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 120, g: 80, b: 200), timestamp: 1)
    let pipeline = CoreImagePipeline(preset: .identity)

    let out = try await pipeline.render(input)
    let c = try centerPixel(out.pixelBuffer)

    // Tolérance de 2 niveaux : conversions de couleurs éventuelles du GPU.
    #expect(abs(c.r - 120) <= 2)
    #expect(abs(c.g - 80) <= 2)
    #expect(abs(c.b - 200) <= 2)
}

@Test func renderWritesToANewBuffer() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 100, g: 100, b: 100), timestamp: 3.5)
    let out = try await CoreImagePipeline().render(input)

    #expect(out.pixelBuffer !== input.pixelBuffer)   // jamais l'entrée modifiée
    #expect(out.width == input.width)
    #expect(out.height == input.height)
    #expect(out.timestamp == 3.5)                    // l'horodatage est conservé
}

@Test func positiveExposureBrightens() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 90, g: 90, b: 90), timestamp: 0)
    let bright = CoreImagePipeline(preset: AmbiancePreset(id: "b", name: "B", exposure: 1))

    let before = luminance(try centerPixel(input.pixelBuffer))
    let after = luminance(try centerPixel(try await bright.render(input).pixelBuffer))
    #expect(after > before + 20)
}

@Test func negativeExposureDarkens() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 160, g: 160, b: 160), timestamp: 0)
    let dark = CoreImagePipeline(preset: AmbiancePreset(id: "d", name: "D", exposure: -1))

    let before = luminance(try centerPixel(input.pixelBuffer))
    let after = luminance(try centerPixel(try await dark.render(input).pixelBuffer))
    #expect(after < before - 20)
}

@Test func zeroSaturationProducesGray() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 220, g: 40, b: 40), timestamp: 0)
    let gray = CoreImagePipeline(preset: AmbiancePreset(id: "g", name: "G", saturation: 0))

    let c = try centerPixel(try await gray.render(input).pixelBuffer)
    #expect(abs(c.r - c.g) <= 3)
    #expect(abs(c.g - c.b) <= 3)
}

@Test func outOfRangePresetIsClampedNotCrashing() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 128, g: 128, b: 128), timestamp: 0)
    let wild = AmbiancePreset(id: "w", name: "W", exposure: .nan, saturation: 999, contrast: -50)
    let out = try await CoreImagePipeline(preset: wild).render(input)

    let c = try centerPixel(out.pixelBuffer)
    #expect((0...255).contains(c.r) && (0...255).contains(c.g) && (0...255).contains(c.b))
}