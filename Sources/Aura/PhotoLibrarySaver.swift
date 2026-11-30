import Photos

/// Écriture de la photo finale dans la photothèque.
///
/// On passe les octets JPEG directement à `PHAssetCreationRequest` plutôt que
/// d'écrire un fichier temporaire : pas de nettoyage à faire, et le fichier
/// déposé dans la pellicule est exactement celui qu'on a encodé.
enum PhotoLibrarySaver {
    enum SaveError: LocalizedError {
        case notAuthorized
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "Accès à la pellicule refusé"
            case .failed(let reason): reason
            }
        }
    }

    static func save(jpeg: Data) async throws {
        try await requestAuthorization()

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpeg, options: nil)
            } completionHandler: { success, error in
                if success {
                    cont.resume()
                } else {
                    cont.resume(throwing: SaveError.failed(
                        error?.localizedDescription ?? "écriture impossible"
                    ))
                }
            }
        }
    }

    /// Écrit une vidéo déjà encodée dans la pellicule.
    ///
    /// `PHAssetCreationRequest` prend l'URL telle quelle : pas de copie
    /// intermédiaire, le fichier temporaire peut être supprimé après.
    static func save(video url: URL) async throws {
        try await requestAuthorization()

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: url, options: nil)
            } completionHandler: { success, error in
                if success {
                    cont.resume()
                } else {
                    cont.resume(throwing: SaveError.failed(
                        error?.localizedDescription ?? "écriture impossible"
                    ))
                }
            }
        }
    }

    private static func requestAuthorization() async throws {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited:
            return
        case .notDetermined:
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                throw SaveError.notAuthorized
            }
        default:
            throw SaveError.notAuthorized
        }
    }
}
