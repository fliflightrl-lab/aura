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

// MARK: - Atmosphère : grain et halation

/// Buffer noir avec un carré blanc au centre : de quoi mesurer un halo.
private func blockBuffer(size: Int = 256, block: Int = 96) throws -> CVPixelBuffer {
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
    let origin = (size - block) / 2
    for y in 0..<size {
        for x in 0..<size {
            let inside = x >= origin && x < origin + block && y >= origin && y < origin + block
            let v: UInt8 = inside ? 255 : 0
            let p = base + y * stride + x * 4
            p[0] = v; p[1] = v; p[2] = v; p[3] = 255
        }
    }
    return pb
}

/// Pixel en (x, y), en (r, g, b).
private func pixel(_ buffer: CVPixelBuffer, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int) {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let p = base + y * stride + x * 4
    return (Int(p[2]), Int(p[1]), Int(p[0]))
}

/// Écart entre le pixel le plus clair et le plus sombre d'une ligne d'échantillons.
private func spread(_ buffer: CVPixelBuffer, samples: Int = 24) throws -> Int {
    var values: [Int] = []
    for i in 0..<samples {
        values.append(try pixel(buffer, x: 6 + i * 2, y: 10 + i * 2).r)
    }
    return (values.max() ?? 0) - (values.min() ?? 0)
}

@Test func grainBreaksUpAFlatImage() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 128, g: 128, b: 128), timestamp: 0)
    let grainy = CoreImagePipeline(preset: AmbiancePreset(id: "g", name: "G", grain: 0.9))

    let out = try await grainy.render(input).pixelBuffer
    let delta = try spread(out)

    #expect(delta >= 4, "grain invisible : écart max-min = \(delta)")
}

@Test func zeroGrainLeavesAFlatImageFlat() async throws {
    // Preset non neutre (l'exposition change la valeur) mais sans grain : la
    // chaîne tourne, et elle ne doit pas inventer de texture.
    let input = Frame(pixelBuffer: try solidBuffer(r: 128, g: 128, b: 128), timestamp: 0)
    let clean = CoreImagePipeline(preset: AmbiancePreset(id: "c", name: "C", exposure: 0.05))

    let out = try await clean.render(input).pixelBuffer
    let delta = try spread(out)

    #expect(delta <= 1, "sans grain, l'image doit rester unie : écart = \(delta)")
}

@Test func halationGlowsAroundHighlights() async throws {
    let input = Frame(pixelBuffer: try blockBuffer(), timestamp: 0)
    let plain = CoreImagePipeline(preset: AmbiancePreset(id: "p", name: "P", contrast: 1.02))
    let glowing = CoreImagePipeline(
        preset: AmbiancePreset(id: "h", name: "H", contrast: 1.02, halation: 0.9)
    )

    let withoutGlow = try await plain.render(input).pixelBuffer
    let withGlow = try await glowing.render(input).pixelBuffer

    // Le carré blanc de 96 px est centré dans 256 px : son bord gauche est en
    // x = 80. On mesure juste à l'extérieur du bord (x = 79), là où le halo doit
    // déborder, et dans le coin opposé, où il ne doit rien se passer. Mesurer à
    // 1 px du bord plutôt qu'à 5 rend le test indépendant de la largeur exacte
    // du flou : au bord, le halo vaut toujours environ la moitié du maximum.
    let before = try pixel(withoutGlow, x: 79, y: 128)
    let after = try pixel(withGlow, x: 79, y: 128)
    let far = try pixel(withGlow, x: 4, y: 4)
    let core = try pixel(withGlow, x: 128, y: 128)

    #expect(before.r < 4, "hors du carré et sans halation, l'image doit être noire : \(before)")
    #expect(after.r > before.r + 12, "pas de halo : \(before) -> \(after)")
    #expect(after.r > after.b, "la halation doit être chaude, pas blanche : \(after)")
    #expect(far.r < 4, "le halo ne doit pas envahir toute l'image : \(far)")
    #expect(core.r > 200, "le halo ne doit pas éteindre la haute lumière : \(core)")
}

@Test func higherTemperatureShiftsTowardRed() async throws {
    let input = Frame(pixelBuffer: try solidBuffer(r: 128, g: 128, b: 128), timestamp: 0)
    let neutral = CoreImagePipeline(preset: AmbiancePreset(id: "n", name: "N", contrast: 1.01))
    let warm = CoreImagePipeline(
        preset: AmbiancePreset(id: "w", name: "W", temperature: 8200, contrast: 1.01)
    )

    let cool = try pixel(try await neutral.render(input).pixelBuffer, x: 32, y: 32)
    let hot = try pixel(try await warm.render(input).pixelBuffer, x: 32, y: 32)

    // Départage une bonne fois : une température plus haute doit réchauffer
    // l'image. Si ce test casse, c'est le sens de CITemperatureAndTint qui est
    // inversé, et tous les presets chauds le sont aussi.
    #expect(
        hot.r - hot.b > cool.r - cool.b,
        "8200 K devrait être plus chaud que 6500 K : neutre \(cool), chaud \(hot)"
    )
}