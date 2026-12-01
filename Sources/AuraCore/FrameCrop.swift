import CoreGraphics
import CoreImage
import CoreVideo

/// Recadrage de la capture sur ce que montre l'aperçu.
///
/// L'aperçu est une frame du capteur ; la photo, elle, sort au rapport natif
/// du capteur (4:3 sur l'iPhone 14). Si les deux ne partagent pas le même
/// rapport, la photo montre plus large que ce qui a été cadré — exactement le
/// mensonge qu'une app « on ne recadre pas après » ne peut pas se permettre.
///
/// Toute la géométrie vit ici, en fonctions pures : c'est testable sans GPU
/// et sans caméra, contrairement au reste du chemin de capture.
public enum FrameCrop {
    /// Rectangle centré de rapport `aspect` (largeur / hauteur), inscrit dans
    /// `extent`, aligné sur des pixels entiers.
    ///
    /// Un rapport absurde (nul, négatif, infini, NaN) rend l'image entière
    /// plutôt qu'un rectangle vide : en cas de doute, on ne rogne rien.
    public static func rect(aspect: CGFloat, in extent: CGRect) -> CGRect {
        guard aspect.isFinite, aspect > 0,
              extent.width >= 1, extent.height >= 1
        else { return extent }

        let current = extent.width / extent.height

        if current > aspect {
            // Plus large que voulu : on rogne les côtés.
            let width = (extent.height * aspect).rounded(.down)
            guard width >= 1 else { return extent }
            return CGRect(
                x: extent.minX + ((extent.width - width) / 2).rounded(.down),
                y: extent.minY,
                width: width,
                height: extent.height
            )
        }

        if current < aspect {
            // Plus haut que voulu : on rogne en haut et en bas.
            let height = (extent.width / aspect).rounded(.down)
            guard height >= 1 else { return extent }
            return CGRect(
                x: extent.minX,
                y: extent.minY + ((extent.height - height) / 2).rounded(.down),
                width: extent.width,
                height: height
            )
        }

        return extent
    }

    /// Taille de sortie après recadrage à `aspect`, en pixels entiers.
    ///
    /// L'encodeur vidéo exige ses dimensions AVANT la première frame : sans
    /// cette fonction, un cadrage 16:9 serait encodé dans un buffer 4:3 et
    /// l'image serait étirée à la lecture.
    ///
    /// Un rapport absurde rend la taille telle quelle : on ne devine pas un
    /// cadrage qu'on ne sait pas calculer.
    public static func size(_ size: CGSize, croppedTo aspect: CGFloat?) -> CGSize {
        guard let aspect, aspect.isFinite, aspect > 0,
              size.width >= 1, size.height >= 1
        else { return size }

        let current = size.width / size.height

        if current > aspect {
            let width = (size.height * aspect).rounded(.down)
            guard width >= 1 else { return size }
            return CGSize(width: width, height: size.height)
        }

        if current < aspect {
            let height = (size.width / aspect).rounded(.down)
            guard height >= 1 else { return size }
            return CGSize(width: size.width, height: height)
        }

        return size
    }
}

extension CIImage {
    /// Recadre l'image au rapport demandé, centré, et ramène l'origine à zéro.
    ///
    /// L'origine est ramenée à zéro exprès : `CIContext.render(_:to:)` et
    /// l'encodage JPEG interprètent l'étendue de l'image, pas le buffer. Une
    /// image qui commencerait à (100, 50) se retrouverait décalée.
    func cropped(aspect: CGFloat) -> CIImage {
        let rect = FrameCrop.rect(aspect: aspect, in: extent)
        guard rect != extent else { return self }
        return cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }
}

/// Création des buffers de travail.
///
/// Un seul endroit qui décide du format de pixel : RGBA8 compatible IOSurface
/// et Metal, pour que Core Image écrive directement dedans sans conversion.
public enum PixelBufferFactory {
    public static func make(width: Int, height: Int) throws -> CVPixelBuffer {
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
