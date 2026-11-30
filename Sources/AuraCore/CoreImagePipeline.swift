import CoreImage
import CoreVideo
import Foundation

/// Chaîne de rendu Core Image : exposition, balance des blancs, tonalité,
/// saturation, vignettage. Le grain et la halation viennent dans un second
/// temps (kernel Metal) et ne sont PAS appliqués ici.
///
/// Contrat `RenderPipeline` : lit `frame`, écrit dans un NOUVEAU buffer.
///
/// Le `CIContext` est créé une seule fois : il est coûteux à instancier et
/// c'est lui qui détient le cache GPU. Les presets, eux, changent librement.
public final class CoreImagePipeline: RenderPipeline, @unchecked Sendable {
    private let context: CIContext
    private let lock = NSLock()
    private var _preset: AmbiancePreset

    public init(preset: AmbiancePreset = .identity) {
        // sRGB de travail : cohérent avec JPEG/HEIF, et évite un aller-retour
        // de conversion de couleurs sur chaque frame de l'aperçu.
        self.context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            .cacheIntermediates: false,
        ])
        self._preset = preset.clamped()
    }

    public var preset: AmbiancePreset {
        get { lock.withLock { _preset } }
        set { lock.withLock { _preset = newValue.clamped() } }
    }

    public func render(_ frame: Frame) async throws -> Frame {
        let preset = self.preset
        let input = CIImage(cvPixelBuffer: frame.pixelBuffer)

        // Preset neutre : on évite tout travail GPU et toute dérive de couleur.
        let output = preset.isIdentity ? input : apply(preset, to: input)

        let target = try Self.makeBuffer(width: frame.width, height: frame.height)
        context.render(output, to: target)
        return Frame(pixelBuffer: target, timestamp: frame.timestamp)
    }

    // MARK: - Chaîne de filtres

    private func apply(_ p: AmbiancePreset, to image: CIImage) -> CIImage {
        var result = image
        let extent = image.extent

        // 1. Exposition
        if p.exposure != 0 {
            result = result.applyingFilter("CIExposureAdjust", parameters: [
                kCIInputEVKey: p.exposure,
            ])
        }

        // 2. Balance des blancs (température en K, teinte vert/magenta)
        if p.temperature != 6500 || p.tint != 0 {
            result = result.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: p.temperature, y: p.tint * 100),
            ])
        }

        // 3. Saturation et contraste
        if p.saturation != 1 || p.contrast != 1 {
            result = result.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: p.saturation,
                kCIInputContrastKey: p.contrast,
            ])
        }

        // 4. Ombres relevées / hautes lumières adoucies
        if p.shadowLift > 0 || p.highlightSoftness > 0 {
            result = result.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": p.shadowLift,
                "inputHighlightAmount": 1 - p.highlightSoftness,
            ])
        }

        // 5. Vignettage
        if p.vignette > 0 {
            result = result.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: p.vignette * 2,
                kCIInputRadiusKey: max(extent.width, extent.height) * 0.0006 + 1.2,
            ])
        }

        // Les filtres peuvent déborder de l'étendue d'origine : on recadre.
        return result.cropped(to: extent)
    }

    // MARK: - Tampons

    private static func makeBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        let attributes: [CFString: Any] = [
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer
        )
        guard status == kCVReturnSuccess, let buffer else {
            throw FrameSourceError.configurationFailed("CVPixelBufferCreate: \(status)")
        }
        return buffer
    }
}