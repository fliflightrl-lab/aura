@preconcurrency import AVFoundation
import CoreVideo
import Foundation

/// Écriture d'un fichier vidéo filtré.
///
/// Contrat volontairement étroit : l'appelant prête un buffer de destination,
/// cette classe l'encode. Aucune connaissance de la caméra, de la chaîne de
/// rendu ni de la photothèque — c'est ce qui permet de la tester sans caméra,
/// avec des buffers synthétiques.
///
/// Threading : `appendVideo` est appelé depuis la file de sortie vidéo,
/// `appendAudio` depuis la file de sortie audio. `AVAssetWriter` accepte deux
/// entrées écrites en parallèle ; seul l'instant de départ de session est
/// partagé, et il est protégé par `lock`.
///
/// Le fichier produit n'est pas un livrable : l'appelant le déplace dans la
/// photothèque puis le supprime.
public final class VideoRecording: @unchecked Sendable {
    /// Rend une frame source dans un buffer de destination.
    ///
    /// Rend `false` pour abandonner la frame (échec de rendu) : mieux vaut une
    /// image manquante qu'une frame corrompue dans le fichier.
    public typealias Renderer = @Sendable (CVPixelBuffer, CVPixelBuffer) -> Bool

    /// Fichier en cours d'écriture.
    public let url: URL

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let renderer: Renderer
    private let lock = NSLock()
    /// Instant de la première frame. Invalide tant qu'aucune frame n'est passée.
    private var sessionStart: CMTime = .invalid
    /// Frames réellement écrites dans le fichier.
    ///
    /// Une frame refusée par le renderer, ou que l'adaptateur rejette, ne
    /// compte pas : c'est ce compteur — pas `sessionStart` — qui décide si le
    /// fichier vaut la peine d'exister. Sans lui, un enregistrement où tout a
    /// été refusé rendait un fichier sans piste, qu'AVFoundation refusait
    /// ensuite d'ouvrir.
    private var appendedFrames = 0

    public init(
        url: URL,
        width: Int,
        height: Int,
        audioSettings: [String: Any]?,
        renderer: @escaping Renderer
    ) throws {
        guard width >= 2, height >= 2, width % 2 == 0, height % 2 == 0 else {
            throw FrameSourceError.captureFailed(
                "dimensions vidéo invalides : \(width)×\(height)"
            )
        }

        self.writer = try Self.makeWriter(url: url)
        self.url = url
        self.renderer = renderer

        // H.264 : décodé partout, encodé en matériel sur l'A15. HEVC donnerait
        // un fichier plus petit mais se partage moins bien.
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(4_000_000, width * height * 5),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 30,
            ],
        ]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else {
            throw FrameSourceError.captureFailed("entrée vidéo refusée")
        }
        writer.add(videoInput)
        self.videoInput = videoInput

        self.adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
        )

        // Sans réglages audio (micro refusé, appareil sans micro), on enregistre
        // une vidéo muette plutôt que rien du tout.
        if let audioSettings {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                self.audioInput = input
            } else {
                self.audioInput = nil
            }
        } else {
            self.audioInput = nil
        }

        guard writer.startWriting() else {
            throw FrameSourceError.captureFailed(
                "démarrage d'écriture : \(writer.error?.localizedDescription ?? "inconnu")"
            )
        }
    }

    private static func makeWriter(url: URL) throws -> AVAssetWriter {
        do {
            return try AVAssetWriter(outputURL: url, fileType: .mov)
        } catch {
            throw FrameSourceError.captureFailed("writer : \(error.localizedDescription)")
        }
    }

    // MARK: - Alimentation

    /// Ajoute une frame vidéo, rendue dans un buffer du pool de l'encodeur.
    ///
    /// Appelée en temps réel depuis la file de sortie caméra : elle ne bloque
    /// jamais. Si l'encodeur est en retard, la frame est abandonnée.
    public func appendVideo(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard time.isNumeric, writer.status == .writing else { return }
        guard videoInput.isReadyForMoreMediaData else { return }

        if lock.withLock({ !sessionStart.isValid }) {
            // La session doit démarrer sur un instant valide, et une seule fois.
            writer.startSession(atSourceTime: time)
            lock.withLock { sessionStart = time }
        }

        guard let pool = adaptor.pixelBufferPool else { return }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) == kCVReturnSuccess,
              let destination
        else { return }

        guard renderer(buffer, destination) else { return }
        guard adaptor.append(destination, withPresentationTime: time) else { return }
        lock.withLock { appendedFrames += 1 }
    }

    /// Ajoute un paquet audio tel quel.
    ///
    /// Les échantillons arrivés avant la première frame vidéo sont ignorés :
    /// on ne peut pas écrire avant `startSession`.
    public func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let audioInput, writer.status == .writing else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let start = lock.withLock { sessionStart }
        guard start.isValid, time >= start else { return }
        guard audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sampleBuffer)
    }

    // MARK: - Clôture

    /// Ferme le fichier et rend son URL.
    ///
    /// Lève si rien n'a pu être enregistré : un fichier de zéro octet dans la
    /// pellicule serait pire qu'un message d'erreur.
    public func finish() async throws -> URL {
        guard lock.withLock({ appendedFrames > 0 }) else {
            // Rien n'a été écrit : on efface le fichier vide plutôt que de
            // rendre une URL que la photothèque refuserait.
            cancel()
            throw FrameSourceError.captureFailed("aucune image capturée")
        }
        guard writer.status == .writing else {
            throw FrameSourceError.captureFailed(
                "écriture déjà terminée (\(writer.status.rawValue))"
            )
        }

        videoInput.markAsFinished()
        audioInput?.markAsFinished()

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }

        guard writer.status == .completed else {
            throw FrameSourceError.captureFailed(
                writer.error?.localizedDescription ?? "écriture vidéo interrompue"
            )
        }
        return url
    }

    /// Abandonne l'écriture et efface le fichier partiel.
    public func cancel() {
        if writer.status == .writing {
            writer.cancelWriting()
        }
        try? FileManager.default.removeItem(at: url)
    }
}
