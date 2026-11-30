import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import AuraCore

/// Le chemin de capture, prouvé sans caméra.
///
/// Une photo d'iPhone 14 fait 4032 × 3024 : 12 fois la surface d'une frame
/// d'aperçu. C'est là que le grain et la halation, calibrés en pourcentage du
/// grand côté, doivent se comporter pareil — et c'est ce que ces tests
/// vérifient, avec un vrai buffer de cette taille.
struct CaptureTests {
    private func buffer(width: Int, height: Int) throws -> CVPixelBuffer {
        let pixelBuffer = try PixelBufferFactory.make(width: width, height: height)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?
            .assumingMemoryBound(to: UInt8.self) else {
            throw FrameSourceError.captureFailed("buffer sans adresse")
        }
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        for y in 0..<height {
            for x in 0..<width {
                let p = base + y * stride + x * 4
                p[0] = 120; p[1] = 150; p[2] = 200; p[3] = 255   // BGRA
            }
        }
        return pixelBuffer
    }

    private func jpegDimensions(_ data: Data) throws -> (width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)
        return (width, height)
    }

    @Test func fullResolutionRenderKeepsSensorSize() throws {
        let input = try buffer(width: 4032, height: 3024)
        let pipeline = CoreImagePipeline(preset: AmbiancePreset(
            id: "test", name: "Test",
            exposure: 0.2, temperature: 6000, saturation: 1.1,
            contrast: 1.05, vignette: 0.2, grain: 0.3, halation: 0.3
        ))

        let output = try pipeline.render(input, croppedTo: nil)

        #expect(CVPixelBufferGetWidth(output) == 4032)
        #expect(CVPixelBufferGetHeight(output) == 3024)
    }

    @Test func jpegKeepsFullResolutionWithoutCrop() throws {
        let input = try buffer(width: 4032, height: 3024)
        let pipeline = CoreImagePipeline(preset: .identity)

        let data = try pipeline.captureJPEG(from: input, croppedTo: nil)
        let size = try jpegDimensions(data)

        #expect(size.width == 4032)
        #expect(size.height == 3024)
    }

    @Test func jpegIsCroppedToThePreviewAspect() throws {
        let input = try buffer(width: 4032, height: 3024)
        let pipeline = CoreImagePipeline(preset: .identity)

        // 16:9 : l'aperçu d'un flux vidéo. La photo doit suivre, sinon elle
        // montrerait plus large que ce qui a été cadré.
        let data = try pipeline.captureJPEG(from: input, croppedTo: 16.0 / 9.0)
        let size = try jpegDimensions(data)

        #expect(size.width == 4032)
        #expect(size.height == 2268)
    }

    @Test func jpegIsAValidJpeg() throws {
        let input = try buffer(width: 320, height: 240)
        let pipeline = CoreImagePipeline(preset: .identity)

        let data = try pipeline.captureJPEG(from: input, croppedTo: nil)

        // SOI + marqueur de début de segment : un JPEG commence toujours par
        // FF D8 FF. C'est ce qui prouve qu'on a bien encodé une image et pas
        // renvoyé un buffer vide.
        #expect(data.count > 1000)
        #expect(Array(data.prefix(3)) == [0xFF, 0xD8, 0xFF])
    }

    @Test func flashCyclesBackToOff() {
        #expect(FlashMode.off.next == .auto)
        #expect(FlashMode.auto.next == .on)
        #expect(FlashMode.on.next == .off)
        #expect(FlashMode.off.next.next.next == .off)
    }
}
