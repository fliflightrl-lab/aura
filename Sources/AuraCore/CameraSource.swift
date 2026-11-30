@preconcurrency import AVFoundation
import CoreVideo
import Foundation

/// Source de frames live depuis la caméra arrière.
///
/// Ne se teste PAS en CI ni en simulateur (aucune caméra) : uniquement sur
/// appareil. Toute la logique testable vit dans `FileFrameSource` et dans la
/// chaîne de rendu ; cette classe reste volontairement mince.
///
/// Threading : `AVCaptureSession` est configurée et démarrée sur `sessionQueue`
/// (jamais sur le main actor, `startRunning()` est bloquant). Les frames
/// arrivent sur `outputQueue`, une file série distincte.
public final class CameraSource: NSObject, FrameSource, @unchecked Sendable {
    public let frames: AsyncStream<Frame>
    private let continuation: AsyncStream<Frame>.Continuation

    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "aura.camera.session")
    private let outputQueue = DispatchQueue(label: "aura.camera.output")

    public override init() {
        let (stream, continuation) = AsyncStream<Frame>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        self.frames = stream
        self.continuation = continuation
        super.init()
    }

    public func start() async throws {
        try await Self.requestPermission()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                do {
                    try configure()
                    session.startRunning()
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
                cont.resume()
            }
        }
        continuation.finish()
    }

    // MARK: - Configuration

    private func configure() throws {
        guard session.inputs.isEmpty else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // 1080p suffit pour l'aperçu : 7,9 Mo par frame RGBA8.
        // Le 12 MP n'est utilisé que pour la capture finale.
        session.sessionPreset = .hd1920x1080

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

        // BGRA : format natif de Core Image / Metal, pas de conversion YUV.
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        // On préfère perdre une frame que accumuler du retard.
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: outputQueue)

        guard session.canAddOutput(videoOutput) else {
            throw FrameSourceError.configurationFailed("canAddOutput")
        }
        session.addOutput(videoOutput)

        // Portrait : l'orientation est appliquée au capteur, pas au rendu.
        if let connection = videoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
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
}

extension CameraSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        continuation.yield(Frame(pixelBuffer: pixelBuffer, timestamp: time))
    }
}