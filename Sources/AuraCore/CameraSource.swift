@preconcurrency import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// Intention de flash, indépendante d'AVFoundation pour que l'interface n'ait
/// pas à importer le framework de capture.
public enum FlashMode: String, CaseIterable, Sendable {
    case off
    case auto
    case on

    var avMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: .off
        case .auto: .auto
        case .on: .on
        }
    }

    /// Cycle du bouton flash : éteint → automatique → allumé → éteint.
    public var next: FlashMode {
        switch self {
        case .off: .auto
        case .auto: .on
        case .on: .off
        }
    }
}

/// Objectif arrière utilisé par la session.
///
/// Le 0.5× n'est pas un cran de zoom : c'est un autre capteur, donc un autre
/// appareil à brancher dans la session. Deux optiques, un seul état — si
/// l'ultra grand-angle manque, on ne l'annonce pas.
public enum CameraLens: String, CaseIterable, Identifiable, Sendable {
    case ultraWide
    case wide

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ultraWide: "0.5×"
        case .wide: "1×"
        }
    }
}

/// Source de frames live depuis la caméra, et point d'entrée de la capture.
///
/// Ne se teste PAS en CI ni en simulateur (aucune caméra) : uniquement sur
/// appareil. Toute la logique testable vit dans `FileFrameSource`, dans
/// `FrameCrop` et dans la chaîne de rendu ; cette classe reste volontairement
/// mince et ne fait que piloter `AVCaptureSession`.
///
/// Threading : `AVCaptureSession` est configurée et démarrée sur `sessionQueue`
/// (jamais sur le main actor, `startRunning()` est bloquant). Les frames
/// arrivent sur `outputQueue`, une file série distincte. L'état partagé avec
/// le main actor (`isCaptureAvailable`, flash, capture en cours) est protégé
/// par `stateLock`.
public final class CameraSource: NSObject, FrameSource, @unchecked Sendable {
    /// Le flux de la session courante.
    ///
    /// Il change à chaque `start()` : un `AsyncStream` dont le consommateur a
    /// été annulé est terminé pour de bon, et le réutiliser figerait l'aperçu.
    public var frames: AsyncStream<Frame> { frameStream.stream }
    private let frameStream = FrameStream()

    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let sessionQueue = DispatchQueue(label: "aura.camera.session")
    private let outputQueue = DispatchQueue(label: "aura.camera.output")
    private let audioQueue = DispatchQueue(label: "aura.camera.audio")

    private let stateLock = NSLock()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var captureAvailable = false
    private var frontCamera = false
    private var lens: CameraLens = .wide
    private var flash: FlashMode = .off
    private var captureInFlight = false
    private var pendingCapture: CheckedContinuation<Frame, Error>?
    /// Dernière taille de frame vue : c'est elle qui dimensionne l'encodeur,
    /// qui exige ses dimensions avant la première image.
    private var lastFrameSize: CGSize?
    private var recording: VideoRecording?
    /// Vrai entre `start()` et `stop()` : c'est ce qui autorise la reprise
    /// automatique. Une session arrêtée volontairement ne doit pas revivre.
    private var wantsRunning = false
    private var observers: [NSObjectProtocol] = []

    public override init() {
        super.init()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        frameStream.finish()
    }

    // MARK: - État observable depuis le main actor

    /// Faux si la session a refusé la sortie photo. L'aperçu fonctionne alors,
    /// mais le déclencheur doit l'expliquer au lieu de ne rien faire.
    public var isCaptureAvailable: Bool {
        stateLock.withLock { captureAvailable }
    }

    public var isUsingFrontCamera: Bool {
        stateLock.withLock { frontCamera }
    }

    /// Optique arrière réellement branchée dans la session.
    public var currentLens: CameraLens {
        stateLock.withLock { lens }
    }

    /// Vrai si l'appareil possède un capteur ultra grand-angle arrière.
    ///
    /// Lu à chaque appel : le matériel ne change pas, mais cette valeur
    /// décide de l'affichage d'un bouton — un état figé au démarrage
    /// afficherait un 0.5× qui ne fait rien.
    public var isUltraWideAvailable: Bool {
        AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
    }

    public func setFlash(_ mode: FlashMode) {
        stateLock.withLock { flash = mode }
    }

    public var flashMode: FlashMode {
        stateLock.withLock { flash }
    }

    // MARK: - Cycle de vie

    public func start() async throws {
        try await Self.requestPermission()
        stateLock.withLock { wantsRunning = true }
        installObservers()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                do {
                    // Flux neuf AVANT la première frame : `frames` est lu par
                    // le consommateur juste après `start()`, et il doit
                    // désigner cette session-ci.
                    frameStream.renew()
                    try configure()
                    if !session.isRunning { session.startRunning() }
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        stateLock.withLock { wantsRunning = false }
        // Un enregistrement en cours ne survit pas à l'arrêt de la session :
        // il n'y aurait plus de frames pour le terminer proprement.
        let pending = stateLock.withLock { () -> VideoRecording? in
            let current = recording
            recording = nil
            return current
        }
        pending?.cancel()

        // On ne termine PAS le flux ici : la session suivante en ouvre un
        // neuf (voir `frameStream.renew()`), et terminer maintenant ferait
        // sortir un consommateur qui s'apprête à redémarrer.
        // après `finish()`, et l'app doit pouvoir repasser au premier plan
        // après un passage en arrière-plan. Le flux meurt avec l'objet.
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
                detachAudio()
                cont.resume()
            }
        }
        finish(.failure(FrameSourceError.captureFailed("session arrêtée")))
    }

    // MARK: - Reprise après interruption

    /// iOS peut suspendre la session sans passer par `stop()` : appel
    /// entrant, Siri, autre app qui prend la caméra, erreur d'exécution.
    /// Sans reprise, l'aperçu reste sur la dernière image — c'est le gel qu'on
    /// voyait en revenant dans l'app.
    private func installObservers() {
        let needsInstall = stateLock.withLock { observers.isEmpty }
        guard needsInstall else { return }

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            AVCaptureSession.runtimeErrorNotification,
            AVCaptureSession.interruptionEndedNotification,
        ]
        let created = names.map { name in
            center.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                self?.recover()
            }
        }
        stateLock.withLock { observers = created }
    }

    /// Relance la session si elle devrait tourner et ne tourne pas.
    private func recover() {
        sessionQueue.async { [self] in
            guard stateLock.withLock({ wantsRunning }), !session.isRunning else { return }
            session.startRunning()
        }
    }

    // MARK: - Configuration

    private func configure() throws {
        guard session.inputs.isEmpty else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // `.photo` et pas `.hd1920x1080` : c'est le preset qui donne à la fois
        // une sortie photo pleine résolution ET un flux vidéo pour l'aperçu.
        // Avec `.hd1920x1080`, la session refuse `AVCapturePhotoOutput`.
        session.sessionPreset = .photo

        guard let device = AVCaptureDevice.default(
            .builtInWideAngleCamera, for: .video, position: .back
        ) else {
            throw FrameSourceError.cameraUnavailable
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw FrameSourceError.configurationFailed("input: \(error.localizedDescription)")
        }
        guard session.canAddInput(input) else {
            throw FrameSourceError.configurationFailed("canAddInput")
        }
        session.addInput(input)
        stateLock.withLock { videoInput = input }

        // BGRA : format natif de Core Image / Metal, pas de conversion YUV.
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        // On préfère perdre une frame que accumuler du retard.
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: outputQueue)

        guard session.canAddOutput(videoOutput) else {
            throw FrameSourceError.configurationFailed("canAddOutput video")
        }
        session.addOutput(videoOutput)

        // La sortie photo peut être refusée selon l'appareil : ce n'est pas une
        // raison de priver l'utilisateur de l'aperçu.
        let canCapture = session.canAddOutput(photoOutput)
        if canCapture {
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality
        }
        stateLock.withLock { captureAvailable = canCapture }

        applyOrientation()
    }

    /// Portrait : l'orientation est appliquée par la connexion, pas au rendu.
    /// À refaire après chaque changement d'entrée, qui recrée les connexions.
    private func applyOrientation() {
        for output in [videoOutput as AVCaptureOutput, photoOutput] {
            if let connection = output.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }

    private static func requestPermission() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                throw FrameSourceError.permissionDenied
            }
        default:
            throw FrameSourceError.permissionDenied
        }
    }

    // MARK: - Bascule avant / arrière

    public func switchCamera() async throws {
        // La position voulue est lue avant d'entrer dans la file : `[self]`
        // dans le bloc et l'état partagé derrière le verrou suffisent.
        let position: AVCaptureDevice.Position = isUsingFrontCamera ? .back : .front
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                do {
                    try replaceCamera(position: position, lens: .wide)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Bascule d'optique arrière : 1× ↔ 0.5×.
    ///
    /// Refusé sur la caméra avant : l'iPhone n'a pas d'ultra grand-angle à
    /// l'avant, et changer de capteur en douce serait un mensonge sur ce que
    /// l'utilisateur voit.
    public func setLens(_ next: CameraLens) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                do {
                    try replaceCamera(position: .back, lens: next)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Branche un autre appareil dans la session, en gardant le reste intact.
    ///
    /// Si le nouvel appareil est refusé, l'ancien est remis : une bascule
    /// ratée ne doit pas laisser un écran noir.
    private func replaceCamera(position: AVCaptureDevice.Position, lens target: CameraLens) throws {
        guard let current = stateLock.withLock({ videoInput }) else {
            throw FrameSourceError.cameraUnavailable
        }

        // L'ultra grand-angle n'existe qu'à l'arrière.
        let resolved: CameraLens = (position == .back && target == .ultraWide)
            ? .ultraWide
            : .wide
        let type: AVCaptureDevice.DeviceType = resolved == .ultraWide
            ? .builtInUltraWideCamera
            : .builtInWideAngleCamera

        guard let device = AVCaptureDevice.default(type, for: .video, position: position) else {
            if resolved == .ultraWide {
                throw FrameSourceError.configurationFailed("Ultra grand-angle indisponible")
            }
            throw FrameSourceError.cameraUnavailable
        }

        let newInput: AVCaptureDeviceInput
        do {
            newInput = try AVCaptureDeviceInput(device: device)
        } catch {
            throw FrameSourceError.configurationFailed("optique : \(error.localizedDescription)")
        }

        session.beginConfiguration()
        session.removeInput(current)
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            stateLock.withLock {
                videoInput = newInput
                frontCamera = position == .front
                lens = resolved
            }
        } else if session.canAddInput(current) {
            // Retour arrière : mieux vaut l'ancienne optique que pas d'image.
            session.addInput(current)
        }
        session.commitConfiguration()

        applyOrientation()
    }

    // MARK: - Mise au point

    /// Met au point et règle l'exposition au point touché.
    ///
    /// `point` est normalisé dans le repère de l'aperçu (origine en haut à
    /// gauche). La conversion vers le repère capteur vit dans `FocusPoint`.
    ///
    /// Tout est facultatif côté matériel : si l'appareil ne sait pas déplacer
    /// son point de mise au point, on ne touche à rien et l'autofocus continu
    /// garde la main. C'est le comportement voulu — mieux vaut l'autofocus par
    /// défaut qu'un réglage qui laisse l'image floue.
    public func focus(at point: CGPoint) {
        let target = FocusPoint.devicePoint(fromPreview: point)

        // L'appareil est relu DANS la file de session plutôt que capturé :
        // `AVCaptureDevice` n'est pas `Sendable`, et la configuration doit de
        // toute façon se faire sur la file qui possède la session.
        sessionQueue.async { [self] in
            guard let device = stateLock.withLock({ videoInput?.device }),
                  (try? device.lockForConfiguration()) != nil
            else { return }
            defer { device.unlockForConfiguration() }

            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = target
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = target
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                }
            }
        }
    }

    // MARK: - Zoom

    /// Facteur de zoom appliqué par le capteur.
    ///
    /// Le zoom est numérique : il se fait dans le flux, donc l'aperçu, la photo
    /// et la vidéo voient exactement la même image. Rien à recadrer après coup.
    public func setZoom(_ factor: CGFloat) {
        sessionQueue.async { [self] in
            guard let device = stateLock.withLock({ videoInput?.device }),
                  (try? device.lockForConfiguration()) != nil
            else { return }
            defer { device.unlockForConfiguration() }

            // `videoMaxZoomFactor` dépend du format actif : on le lit à chaque
            // fois plutôt que de le mémoriser, il change si le format change.
            let target = Zoom.clamped(factor, maxAvailable: device.activeFormat.videoMaxZoomFactor)
            guard device.videoZoomFactor != target else { return }
            // Affectation directe : elle interrompt un éventuel ramp en cours,
            // ce qui est exactement le comportement voulu quand le doigt suit.
            device.videoZoomFactor = target
        }
    }

    /// Facteur maximal que cet appareil accepte réellement, plafonné par `Zoom`.
    public var maximumZoomFactor: CGFloat {
        guard let device = stateLock.withLock({ videoInput?.device }) else { return 1 }
        return Zoom.clamped(.greatestFiniteMagnitude, maxAvailable: device.activeFormat.videoMaxZoomFactor)
    }

    // MARK: - Capture

    /// Capture une photo pleine résolution et rend ses pixels prêts à filtrer.
    ///
    /// Rend un `Frame` plutôt qu'un `CIImage` : c'est le type que la chaîne
    /// consomme partout, il traverse proprement la frontière d'acteur, et la
    /// photo devient un cas particulier du rendu au lieu d'un second chemin.
    public func capturePhoto() async throws -> Frame {
        guard isCaptureAvailable else {
            throw FrameSourceError.captureUnavailable
        }

        let settings = AVCapturePhotoSettings()
        let mode = flashMode
        // Régler un mode non supporté lève une exception Objective-C : sur la
        // caméra avant, il n'y a pas de flash du tout.
        settings.flashMode = photoOutput.supportedFlashModes.contains(mode.avMode)
            ? mode.avMode
            : .off

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Frame, Error>) in
            let alreadyRunning = stateLock.withLock { () -> Bool in
                if captureInFlight { return true }
                captureInFlight = true
                pendingCapture = cont
                return false
            }
            guard !alreadyRunning else {
                cont.resume(throwing: FrameSourceError.captureFailed("capture déjà en cours"))
                return
            }
            sessionQueue.async { [self] in
                photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    /// Réveille l'appelant de la capture, une seule fois.
    ///
    /// Le verrou rend l'opération idempotente : les rappels du délégué peuvent
    /// arriver dans plusieurs ordres (erreur, traitement, fin), et une
    /// continuation ne se reprend jamais deux fois.
    private func finish(_ result: Result<Frame, Error>) {
        let pending = stateLock.withLock { () -> CheckedContinuation<Frame, Error>? in
            let cont = pendingCapture
            pendingCapture = nil
            captureInFlight = false
            return cont
        }
        guard let pending else { return }
        switch result {
        case .success(let frame): pending.resume(returning: frame)
        case .failure(let error): pending.resume(throwing: error)
        }
    }

    private func frame(from photo: AVCapturePhoto) throws -> Frame {
        var image: CIImage

        if let buffer = photo.pixelBuffer {
            image = CIImage(cvPixelBuffer: buffer)
        } else if let data = photo.fileDataRepresentation(),
                  let decoded = CIImage(data: data) {
            // Le JPEG du capteur porte parfois son orientation dans ses
            // métadonnées ; `CIImage(data:)` ne l'applique pas tout seul.
            let exif = decoded.properties[kCGImagePropertyOrientation as String] as? Int ?? 1
            image = exif == 1 ? decoded : decoded.oriented(forExifOrientation: Int32(exif))
        } else {
            throw FrameSourceError.captureFailed("photo sans pixels exploitables")
        }

        let target = try PixelBufferFactory.make(
            width: Int(image.extent.width.rounded()),
            height: Int(image.extent.height.rounded())
        )
        CoreImagePipeline.sharedContext.render(image, to: target)
        return Frame(pixelBuffer: target, timestamp: 0)
    }

    // MARK: - Enregistrement vidéo

    /// Démarre un enregistrement filtré.
    ///
    /// `renderer` reçoit la frame brute et un buffer du pool de l'encodeur :
    /// c'est l'appelant qui décide du rendu, la caméra ne sait rien des presets.
    ///
    /// Le micro est optionnel. Refusé, la vidéo part sans piste audio : mieux
    /// vaut une vidéo muette qu'un bouton qui ne fait rien.
    public func startRecording(
        aspect: CGFloat? = nil,
        renderer: @escaping VideoRecording.Renderer
    ) async throws -> URL {
        _ = await Self.requestMicrophone()

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            sessionQueue.async { [self] in
                do {
                    let audio = attachAudio()
                    guard let size = stateLock.withLock({ lastFrameSize }) else {
                        throw FrameSourceError.captureFailed(
                            "aucune image pour démarrer l'enregistrement"
                        )
                    }
                    let url = FileManager.default.temporaryDirectory
                        .appendingPathComponent("aura-\(UUID().uuidString).mov")
                    // Le cadrage choisi décide de la taille d'encodage : un
                    // 1:1 écrit dans un buffer 4:3 serait étiré à la lecture.
                    let target = Self.videoSize(for: FrameCrop.size(size, croppedTo: aspect))
                    let recording = try VideoRecording(
                        url: url,
                        width: Int(target.width),
                        height: Int(target.height),
                        audioSettings: audio,
                        renderer: renderer
                    )
                    stateLock.withLock { self.recording = recording }
                    cont.resume(returning: url)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Ferme le fichier en cours et rend son URL.
    ///
    /// L'enregistreur est relu DANS la file de session, pas avant : un maintien
    /// relâché très vite peut appeler cet arrêt alors que `startRecording` n'a
    /// pas encore branché l'encodeur. Les deux passent par la même file, donc
    /// l'ordre est garanti et l'arrêt voit forcément l'enregistrement créé.
    public func stopRecording() async throws -> URL {
        let recording: VideoRecording? = await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                detachAudio()
                let current = stateLock.withLock { () -> VideoRecording? in
                    let value = self.recording
                    self.recording = nil
                    return value
                }
                cont.resume(returning: current)
            }
        }
        guard let recording else {
            throw FrameSourceError.captureFailed("aucun enregistrement en cours")
        }
        return try await recording.finish()
    }

    /// Branche le micro sur la session, si l'autorisation le permet.
    ///
    /// Rend les réglages que l'encodeur doit attendre pour accepter ces
    /// échantillons : ils dépendent du matériel, donc de la session.
    ///
    /// Il faut l'entrée ET la sortie : une `AVCaptureAudioDataOutput` seule ne
    /// reçoit rien, il n'y a pas de source audio dans la session.
    private func attachAudio() -> [String: Any]? {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return nil }
        guard !session.outputs.contains(where: { $0 === audioOutput }) else {
            return audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
        }
        guard let device = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: device)
        else { return nil }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard session.canAddInput(input) else { return nil }
        session.addInput(input)

        // On ne règle PAS `audioSettings` : indisponible sur iOS. La sortie
        // livre le format natif du micro, et c'est le writer qui convertit
        // vers l'AAC — d'où les réglages recommandés qu'on lui rend.
        audioOutput.setSampleBufferDelegate(self, queue: audioQueue)

        guard session.canAddOutput(audioOutput) else {
            session.removeInput(input)
            return nil
        }
        session.addOutput(audioOutput)
        stateLock.withLock { audioInput = input }
        return audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
    }

    private func detachAudio() {
        guard session.outputs.contains(where: { $0 === audioOutput }) else { return }
        session.beginConfiguration()
        session.removeOutput(audioOutput)
        let input = stateLock.withLock { () -> AVCaptureDeviceInput? in
            let current = audioInput
            audioInput = nil
            return current
        }
        if let input { session.removeInput(input) }
        session.commitConfiguration()
    }

    private static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    /// Taille d'encodage : rapport conservé, grand côté plafonné à 1920, et
    /// dimensions paires (H.264 y tient ou refuse le fichier).
    ///
    /// Avec le preset `.photo`, la sortie vidéo peut livrer bien plus que
    /// 1080p ; au-delà de cette limite l'encodeur échoue. Réduire ne change
    /// pas le cadrage, seulement la définition du fichier.
    static func videoSize(for size: CGSize) -> CGSize {
        let longEdge = max(size.width, size.height)
        guard longEdge > 0 else { return CGSize(width: 2, height: 2) }
        let scale = longEdge > 1920 ? 1920 / longEdge : 1
        return CGSize(
            width: max(2, (size.width * scale / 2).rounded(.down) * 2),
            height: max(2, (size.height * scale / 2).rounded(.down) * 2)
        )
    }
}

// MARK: - Flux vidéo

extension CameraSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        // Le micro passe par le même délégué, sur une autre file. On teste
        // l'identité de la sortie : c'est le seul moyen de distinguer les deux.
        if output === audioOutput {
            stateLock.withLock { recording }?.appendAudio(sampleBuffer)
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let size = CGSize(
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
        let active = stateLock.withLock { () -> VideoRecording? in
            lastFrameSize = size
            return recording
        }
        active?.appendVideo(pixelBuffer, at: time)

        frameStream.yield(Frame(pixelBuffer: pixelBuffer, timestamp: time.seconds))
    }
}

/// Le micro se déclare à part : `AVCaptureAudioDataOutput` exige son propre
/// protocole, distinct de celui de la vidéo. La méthode, elle, est commune —
/// c'est celle de `AVCaptureOutputSampleBufferDelegate`, déjà écrite ci-dessus.
extension CameraSource: AVCaptureAudioDataOutputSampleBufferDelegate {}

// MARK: - Photo

extension CameraSource: AVCapturePhotoCaptureDelegate {
    public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            finish(.failure(error))
            return
        }
        do {
            finish(.success(try frame(from: photo)))
        } catch {
            finish(.failure(error))
        }
    }
}

/// Filet de sécurité : si le traitement n'a jamais rappelé (échec matériel
/// silencieux), l'appelant ne doit pas rester suspendu indéfiniment.
///
/// `AVCaptureResolvedPhotoSettings`, pas `AVCapturePhotoSettings` : avec le
/// mauvais type, la méthode ne correspondait à aucune exigence du protocole et
/// n'était jamais appelée.
extension CameraSource {
    // `@objc` explicite : dans une extension sans conformance, la méthode ne
    // serait pas exposée à Objective-C, donc jamais retrouvée par sélecteur.
    @objc public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            finish(.failure(error))
        }
    }
}
