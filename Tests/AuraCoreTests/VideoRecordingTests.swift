import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import AuraCore

/// L'écriture vidéo, prouvée sans caméra.
///
/// Le chemin complet est exercé pour de vrai : buffers synthétiques → renderer
/// → encodeur H.264 → fichier relu avec une piste vidéo. C'est la partie de la
/// vidéo qui ne dépend pas du matériel ; le rendu des presets, lui, reste
/// mesuré sur l'appareil.
struct VideoRecordingTests {
    // MARK: - Outils

    private static func buffer(width: Int, height: Int) throws -> CVPixelBuffer {
        let pixelBuffer = try PixelBufferFactory.make(width: width, height: height)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?
            .assumingMemoryBound(to: UInt8.self)
        else {
            throw FrameSourceError.captureFailed("buffer sans adresse")
        }
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        for y in 0..<height {
            for x in 0..<width {
                let p = base + y * stride + x * 4
                p[0] = 90; p[1] = 140; p[2] = 200; p[3] = 255   // BGRA
            }
        }
        return pixelBuffer
    }

    /// Copie ligne à ligne : le buffer de destination vient du pool de
    /// l'encodeur, son pas peut différer de celui de la source.
    private static func copy(_ source: CVPixelBuffer, into destination: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let from = CVPixelBufferGetBaseAddress(source),
              let to = CVPixelBufferGetBaseAddress(destination)
        else { return false }

        let sourceStride = CVPixelBufferGetBytesPerRow(source)
        let destinationStride = CVPixelBufferGetBytesPerRow(destination)
        let rowBytes = min(sourceStride, destinationStride)
        let height = min(CVPixelBufferGetHeight(source), CVPixelBufferGetHeight(destination))
        for y in 0..<height {
            memcpy(to + y * destinationStride, from + y * sourceStride, rowBytes)
        }
        return true
    }

    private static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("aura-test-\(UUID().uuidString).mov")
    }

    // MARK: - Écriture

    @Test func writesAFileWithAPlayableVideoTrack() async throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let recording = try VideoRecording(
            url: url, width: 160, height: 120, audioSettings: nil
        ) { source, destination in
            Self.copy(source, into: destination)
        }

        for frame in 0..<12 {
            // Le writer attend des frames en temps réel : un souffle entre
            // deux évite de tomber sur une file d'encodage saturée, ce qui
            // rendrait le test intermittent sans rien prouver de plus.
            try await Task.sleep(for: .milliseconds(15))
            let source = try Self.buffer(width: 160, height: 120)
            recording.appendVideo(source, at: CMTime(value: CMTimeValue(frame), timescale: 30))
        }

        let output = try await recording.finish()
        #expect(output == url)
        #expect(FileManager.default.fileExists(atPath: output.path))

        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)

        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0)

        let size = try await tracks[0].load(.naturalSize)
        #expect(size.width == 160)
        #expect(size.height == 120)
    }

    @Test func finishingWithoutFramesThrows() async throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let recording = try VideoRecording(
            url: url, width: 160, height: 120, audioSettings: nil
        ) { _, _ in true }

        // Un fichier de zéro octet dans la pellicule serait pire qu'un message
        // d'erreur : on refuse explicitement.
        await #expect(throws: FrameSourceError.self) {
            _ = try await recording.finish()
        }
    }

    @Test func rejectsOddDimensions() {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        // H.264 n'accepte pas une dimension impaire : mieux vaut échouer à la
        // création qu'à la première frame.
        #expect(throws: FrameSourceError.self) {
            _ = try VideoRecording(
                url: url, width: 161, height: 120, audioSettings: nil
            ) { _, _ in true }
        }
    }

    @Test func refusedFramesWriteNothing() async throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        // Un renderer qui refuse toutes les frames ne doit pas produire de
        // fichier « valide » : rien n'a été écrit. Selon le toolchain, clore un
        // writer sans échantillon échoue ou rend un fichier sans piste — les
        // deux sont acceptables, écrire une frame ne l'est pas.
        let recording = try VideoRecording(
            url: url, width: 160, height: 120, audioSettings: nil
        ) { _, _ in false }

        for frame in 0..<5 {
            try await Task.sleep(for: .milliseconds(10))
            let source = try Self.buffer(width: 160, height: 120)
            recording.appendVideo(source, at: CMTime(value: CMTimeValue(frame), timescale: 30))
        }

        if let output = try? await recording.finish() {
            let asset = AVURLAsset(url: output)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            #expect(tracks.isEmpty)
        }
    }

    // MARK: - Géométrie

    @Test func videoSizeCapsTheLongEdgeAndKeepsEvenDimensions() {
        let landscape = CameraSource.videoSize(for: CGSize(width: 4032, height: 3024))
        #expect(landscape.width == 1920)
        #expect(landscape.height == 1440)

        // 1080p portrait tient tel quel : on ne dégrade pas inutilement.
        let portrait = CameraSource.videoSize(for: CGSize(width: 1080, height: 1440))
        #expect(portrait == CGSize(width: 1080, height: 1440))

        // Dimension impaire ramenée au pair inférieur.
        let odd = CameraSource.videoSize(for: CGSize(width: 641, height: 481))
        #expect(odd.width == 640)
        #expect(odd.height == 480)
    }

    // MARK: - Rendu

    @Test func previewIsDownscaledUnderTheCeiling() async throws {
        let pipeline = CoreImagePipeline(preset: .identity, previewMaxDimension: 100)
        let source = try Self.buffer(width: 400, height: 300)

        let rendered = try await pipeline.render(
            Frame(pixelBuffer: source, timestamp: 0)
        )

        #expect(rendered.width == 100)
        #expect(rendered.height == 75)
    }

    @Test func rendersIntoTheProvidedBuffer() throws {
        let pipeline = CoreImagePipeline(preset: .identity)
        let source = try Self.buffer(width: 200, height: 100)
        let destination = try PixelBufferFactory.make(width: 100, height: 50)

        pipeline.render(source, croppedTo: nil, into: destination)

        #expect(CVPixelBufferGetWidth(destination) == 100)

        CVPixelBufferLockBaseAddress(destination, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(destination, .readOnly) }
        let base = try #require(
            CVPixelBufferGetBaseAddress(destination)?.assumingMemoryBound(to: UInt8.self)
        )
        // BGRA : le bleu de la source (90) doit se retrouver en tête.
        #expect(base[0] > 40)
    }
}
