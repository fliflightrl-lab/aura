import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// Source de frames lue depuis un fichier image.
///
/// C'est l'implémentation que la CI exécute : elle n'a aucune caméra.
/// Elle émet la même image à cadence fixe, comme le ferait un capteur,
/// ce qui permet de tester la chaîne de rendu de bout en bout sans appareil.
public final class FileFrameSource: FrameSource {
    public let frames: AsyncStream<Frame>
    private let continuation: AsyncStream<Frame>.Continuation
    /// Frame de référence décodée une fois. Stockée en `Frame` (et non en
    /// `CVPixelBuffer` brut) car `Frame` porte le contrat Sendable : lecture seule.
    private let base: Frame
    private let interval: Duration
    private let state = State()

    /// - Parameters:
    ///   - url: image à décoder (JPEG, HEIC, PNG).
    ///   - framesPerSecond: cadence d'émission simulée.
    public init(url: URL, framesPerSecond: Int = 30) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw FrameSourceError.decodeFailed(url.lastPathComponent)
        }
        self.base = Frame(pixelBuffer: try Self.makePixelBuffer(from: image), timestamp: 0)
        self.interval = .seconds(1.0 / Double(max(1, framesPerSecond)))

        let (stream, continuation) = AsyncStream<Frame>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        self.frames = stream
        self.continuation = continuation
    }

    public func start() async throws {
        await state.start { [base, interval, continuation] in
            Task.detached {
                var tick = 0.0
                while !Task.isCancelled {
                    continuation.yield(Frame(pixelBuffer: base.pixelBuffer, timestamp: tick))
                    tick += 1.0 / 30.0
                    try? await Task.sleep(for: interval)
                }
            }
        }
    }

    public func stop() async {
        await state.stop()
        continuation.finish()
    }

    // MARK: - Décodage

    private static func makePixelBuffer(from image: CGImage) throws -> CVPixelBuffer {
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, image.width, image.height,
            kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer
        )
        guard status == kCVReturnSuccess, let buffer else {
            throw FrameSourceError.decodeFailed("CVPixelBufferCreate: \(status)")
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: image.width, height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            throw FrameSourceError.decodeFailed("CGContext")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }
}

/// Isole la tâche d'émission pour rester `Sendable` sans verrou manuel.
private actor State {
    private var task: Task<Void, Never>?

    func start(_ make: @Sendable () -> Task<Void, Never>) {
        task?.cancel()
        task = make()
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}