import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// Chaîne de rendu Core Image : exposition, balance des blancs, tonalité,
/// saturation, vignettage, halation et grain.
///
/// Contrat `RenderPipeline` : lit `frame`, écrit dans un NOUVEAU buffer.
///
/// Le grain et la halation sont faits avec des filtres publics de Core Image,
/// pas avec un kernel Metal. C'est un choix assumé : ça donne un rendu
/// argentique visible tout de suite, testable, et ça laisse le kernel Metal
/// pour l'optimisation, une fois qu'on saura sur l'iPhone combien de temps
/// coûte chaque étage.
///
/// Le `CIContext` est créé une seule fois : il est coûteux à instancier et
/// c'est lui qui détient le cache GPU. Les presets, eux, changent librement.
public final class CoreImagePipeline: RenderPipeline, @unchecked Sendable {
    /// Contexte partagé par toute l'app.
    ///
    /// Instancier un `CIContext` coûte cher (compilation des kernels) et c'est
    /// lui qui détient le cache GPU : l'aperçu, la capture photo et la vidéo
    /// doivent passer par le même, sinon on paie trois fois.
    ///
    /// `CIContext` est documenté thread-safe et sans état mutable : une seule
    /// instance pour toute l'app suffit.
    public static let sharedContext = CIContext(options: [
        // sRGB de travail : cohérent avec JPEG/HEIF, et évite un aller-retour
        // de conversion de couleurs sur chaque frame.
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        .cacheIntermediates: false,
    ])

    private var context: CIContext { Self.sharedContext }
    private let lock = NSLock()
    private var _preset: AmbiancePreset
    private var _mirrored = false

    /// Plafond du grand côté de l'aperçu, en pixels.
    ///
    /// Avec le preset `.photo`, la session peut livrer des frames nettement
    /// plus grandes que 1080p. Sans ce plafond, le coût du grain et de la
    /// halation dépendrait du réglage de la session au lieu d'être constant :
    /// sur l'A15, c'est la différence entre un aperçu fluide et une
    /// diapositive. La photo, elle, garde sa pleine résolution.
    private let previewMaxDimension: CGFloat

    public init(preset: AmbiancePreset = .identity, previewMaxDimension: CGFloat = 1440) {
        self._preset = preset.clamped()
        self.previewMaxDimension = previewMaxDimension
    }

    public var preset: AmbiancePreset {
        get { lock.withLock { _preset } }
        set { lock.withLock { _preset = newValue.clamped() } }
    }

    /// Miroir horizontal du rendu.
    ///
    /// Un booléen dans le pipeline, pas un paramètre de chaque appel : l'app a
    /// UN rendu pour l'aperçu, la photo et la vidéo, et l'utilisateur attend
    /// que les trois montrent la même image. Basculer ici garantit qu'ils ne
    /// peuvent pas diverger.
    public var mirrored: Bool {
        get { lock.withLock { _mirrored } }
        set { lock.withLock { _mirrored = newValue } }
    }

    public func render(_ frame: Frame) async throws -> Frame {
        let image = oriented(previewSized(CIImage(cvPixelBuffer: frame.pixelBuffer)))
        let preset = self.preset

        // Preset neutre : on évite tout travail GPU et toute dérive de couleur.
        let output = preset.isIdentity ? image : apply(preset, to: image)

        let target = try Self.makeBuffer(
            width: Int(image.extent.width.rounded()),
            height: Int(image.extent.height.rounded())
        )
        context.render(output, to: target)
        return Frame(pixelBuffer: target, timestamp: frame.timestamp)
    }

    /// Ramène la frame d'aperçu sous `previewMaxDimension`.
    ///
    /// Le grain et la halation sont calibrés en pourcentage du grand côté :
    /// ils restent donc identiques visuellement entre l'aperçu réduit et la
    /// photo pleine résolution.
    private func previewSized(_ image: CIImage) -> CIImage {
        let longEdge = max(image.extent.width, image.extent.height)
        guard longEdge > previewMaxDimension, longEdge > 0 else { return image }

        let scale = previewMaxDimension / longEdge
        let size = CGSize(
            width: (image.extent.width * scale).rounded(.down),
            height: (image.extent.height * scale).rounded(.down)
        )
        guard size.width >= 1, size.height >= 1 else { return image }

        return image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Rend une image figée, pour l'éditeur d'ambiance.
    ///
    /// Une seule frame, une seule fois : l'éditeur montre un arrêt sur image
    /// pendant qu'on pousse les curseurs, il ne relance pas la boucle vidéo.
    /// C'est le même `CIContext`, donc le même rendu que l'aperçu live.
    public func image(from frame: Frame) -> CGImage? {
        let image = oriented(previewSized(CIImage(cvPixelBuffer: frame.pixelBuffer)))
        let preset = self.preset
        let output = preset.isIdentity ? image : apply(preset, to: image)
        return context.createCGImage(output, from: image.extent)
    }

    /// Rend dans un buffer fourni par l'appelant.
    ///
    /// Utilisé par l'enregistrement vidéo : l'encodeur impose ses dimensions,
    /// donc c'est lui qui prête le buffer, et Core Image adapte l'image à sa
    /// taille. Évite une allocation par frame.
    public func render(
        _ buffer: CVPixelBuffer,
        croppedTo aspect: CGFloat?,
        into destination: CVPixelBuffer
    ) {
        let image = prepared(CIImage(cvPixelBuffer: buffer), aspect: aspect)
        context.render(image, to: destination)
    }

    /// Rendu d'un buffer, synchrone, avec recadrage optionnel.
    ///
    /// Synchrone volontairement : la vidéo rend une frame toutes les 33 ms,
    /// elle ne peut pas se payer un `await` et une tâche par frame.
    ///
    /// Le recadrage se fait AVANT les filtres : le grain et la halation sont
    /// calibrés sur le grand côté de l'image, donc sur l'image finale.
    public func render(_ buffer: CVPixelBuffer, croppedTo aspect: CGFloat?) throws -> CVPixelBuffer {
        let image = prepared(CIImage(cvPixelBuffer: buffer), aspect: aspect)
        let target = try Self.makeBuffer(
            width: Int(image.extent.width.rounded()),
            height: Int(image.extent.height.rounded())
        )
        context.render(image, to: target)
        return target
    }

    /// Encode la photo finale en JPEG, avec le même recadrage que l'aperçu.
    ///
    /// JPEG et pas HEIF : c'est le format que tout accepte quand on partage,
    /// et c'est celui que mood.camera écrit aussi.
    public func captureJPEG(
        from buffer: CVPixelBuffer,
        croppedTo aspect: CGFloat?,
        quality: Double = 0.95
    ) throws -> Data {
        let image = prepared(CIImage(cvPixelBuffer: buffer), aspect: aspect)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let data = context.jpegRepresentation(
                of: image,
                colorSpace: colorSpace,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
              )
        else {
            throw FrameSourceError.captureFailed("encodage JPEG impossible")
        }
        return data
    }

    /// Encode une miniature JPEG pour la relecture.
    ///
    /// Même chaîne que la photo — même recadrage, même preset, même miroir —
    /// mais réduite avant l'encodage : la relecture affiche des vignettes, pas
    /// des images pleine résolution. Le rendu est identique à la photo, donc la
    /// vignette ne ment pas sur ce qui a été écrit.
    public func thumbnailJPEG(
        from buffer: CVPixelBuffer,
        croppedTo aspect: CGFloat?,
        maxDimension: CGFloat = 640,
        quality: Double = 0.72
    ) throws -> Data {
        var image = prepared(CIImage(cvPixelBuffer: buffer), aspect: aspect)

        let longEdge = max(image.extent.width, image.extent.height)
        if longEdge > maxDimension, longEdge > 0 {
            let scale = maxDimension / longEdge
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let data = context.jpegRepresentation(
                of: image,
                colorSpace: colorSpace,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
              )
        else {
            throw FrameSourceError.captureFailed("vignette impossible")
        }
        return data
    }

    /// Taille en pixels de l'image qui sera écrite, recadrage et preset compris.
    ///
    /// Sert à l'index de la relecture : la taille affichée doit être celle du
    /// fichier, pas celle du buffer d'entrée ni de la vignette.
    public func outputSize(for buffer: CVPixelBuffer, croppedTo aspect: CGFloat?) -> CGSize {
        prepared(CIImage(cvPixelBuffer: buffer), aspect: aspect).extent.size
    }

    /// Applique le preset courant, et rien d'autre.
    private func prepared(_ image: CIImage, aspect: CGFloat?) -> CIImage {
        let preset = self.preset
        var source = image
        if let aspect {
            source = source.cropped(aspect: aspect)
        }
        source = oriented(source)
        // Preset neutre : on évite tout travail GPU et toute dérive de couleur.
        return preset.isIdentity ? source : apply(preset, to: source)
    }

    /// Retourne l'image horizontalement, dans sa propre étendue.
    ///
    /// L'étendue est conservée à l'identique : un miroir qui décalerait
    /// l'image d'un pixel ferait déborder le buffer de l'encodeur et
    /// sortirait un bord noir.
    private func oriented(_ image: CIImage) -> CIImage {
        guard mirrored else { return image }
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1 else { return image }
        let flip = CGAffineTransform(scaleX: -1, y: 1)
            .concatenating(CGAffineTransform(translationX: extent.width, y: 0))
        return image.transformed(by: flip).cropped(to: extent)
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

        // 2. Balance des blancs (température en K, teinte vert/magenta).
        //
        // `CITemperatureAndTint` mappe `inputNeutral` (la lumière de la scène)
        // VERS `inputTargetNeutral` (la lumière du rendu) : augmenter la cible
        // refroidit donc l'image. Nos presets expriment l'inverse — plus le
        // nombre est haut, plus le rendu est chaud — d'où l'inversion ici,
        // ancrée à 6500 K pour que le neutre reste neutre.
        if p.temperature != 6500 || p.tint != 0 {
            result = result.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 13000 - p.temperature, y: -p.tint * 100),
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

        // 6. Halation, puis 7. grain : dans cet ordre, le grain se pose sur le
        // halo au lieu d'être noyé dedans.
        if p.halation > 0 {
            result = applyHalation(result, amount: p.halation, extent: extent)
        }
        if p.grain > 0 {
            result = applyGrain(result, amount: p.grain, extent: extent)
        }

        // Les filtres peuvent déborder de l'étendue d'origine : on recadre.
        return result.cropped(to: extent)
    }

    // MARK: - Halation

    /// Halo chaud autour des hautes lumières, comme la lumière qui traverse la
    /// base d'un film et revient par le dos.
    private func applyHalation(_ image: CIImage, amount: Double, extent: CGRect) -> CIImage {
        // 1. Ne garder que les hautes lumières : tout ce qui est sombre tombe
        //    au noir, tout ce qui approche du blanc reste.
        //
        //    Le `CIColorClamp` n'est pas décoratif : le biais du `CIColorMatrix`
        //    s'applique à TOUS les pixels, donc le fond noir devient -0,62. Sans
        //    bornage, le flou mélange +0,38 (le blanc) avec -0,62 (le noir) et
        //    sort une valeur négative au bord : le halo s'annule lui-même.
        let highlights = image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                "inputBiasVector": CIVector(x: -0.62, y: -0.62, z: -0.62, w: 0),
            ])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
            ])

        // 2. Le halo est un flou large. Le rayon suit la taille de l'image pour
        //    que l'aperçu 1080p et la capture 12 MP donnent le même rendu.
        //    2,5 % du grand côté : c'est large, mais un halo de 3 px ne se voit
        //    pas — c'est justement l'ampleur du halo qui fait le « film ».
        let radius = max(extent.width, extent.height) * 0.025
        let blurred = highlights
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)

        // 3. Teinte chaude : la halation argentique est rouge-orangée, jamais
        //    blanche. L'intensité passe par les gains RVB, pas par l'alpha :
        //    un alpha < 1 sur une image prémultipliée donne un mélange dont le
        //    résultat dépend du mode de composition, et donc un halo fantôme.
        let warm = blurred.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: amount, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: amount * 0.45, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: amount * 0.18, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])

        // 4. Addition : la lumière du halo s'ajoute à l'image. L'addition est
        //    ce que fait physiquement la halation, et contrairement au mode
        //    écran elle ne dépend pas de l'alpha du calque.
        return warm
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
    }

    // MARK: - Grain

    /// Grain argentique : du bruit monochrome, fin, qui bouge à chaque frame.
    private func applyGrain(_ image: CIImage, amount: Double, extent: CGRect) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else {
            return image
        }

        // Bruit monochrome : si les trois canaux ne reçoivent pas la même
        // valeur, on obtient du bruit coloré, qui ne ressemble à aucun grain.
        // L'alpha fixe l'intensité du mélange.
        let gray = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.34, y: 0.34, z: 0.32, w: 0),
            "inputGVector": CIVector(x: 0.34, y: 0.34, z: 0.32, w: 0),
            "inputBVector": CIVector(x: 0.34, y: 0.34, z: 0.32, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: amount * 0.6),
        ])

        // Le grain doit vivre : sans décalage par frame, le motif reste figé et
        // l'image ressemble à une photo scannée posée sur une vidéo.
        let scale: CGFloat = 2.2
        let seed = CGFloat.random(in: 0..<2048)
        let offset = gray
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: seed, y: seed * 0.37))
            .cropped(to: extent)

        return offset
            .applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
    }

    // MARK: - Tampons

    private static func makeBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        try PixelBufferFactory.make(width: width, height: height)
    }
}