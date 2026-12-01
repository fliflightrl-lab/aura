import Foundation

/// Les prises gardées sur l'appareil, pour la relecture.
///
/// Deux fichiers par prise : une miniature JPEG (le rendu exact au moment du
/// déclenchement) et une ligne dans `index.json`. Rien d'autre n'est copié : la
/// photo pleine résolution vit dans la pellicule, la dupliquer ici doublerait
/// l'espace utilisé pour un écran qui n'affiche que des vignettes.
///
/// Acteur plutôt que classe verrouillée : les écritures viennent de la boucle
/// caméra, les lectures de l'interface, et l'index doit rester cohérent entre
/// les deux sans que l'appelant ait à y penser.
public actor CaptureStore {
    /// Dossier de travail. Injecté dans les tests pour ne jamais toucher au
    /// vrai dossier de l'app.
    private let directory: URL
    private let indexURL: URL

    /// Chargé paresseusement : la première lecture ou écriture lit le disque.
    private var entries: [Capture]?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) throws {
        let root = directory ?? Self.defaultDirectory()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.directory = root
        self.indexURL = root.appendingPathComponent("index.json")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    /// `Application Support/Captures`.
    ///
    /// `Application Support` et pas `Caches` : le système peut vider `Caches`
    /// quand le stockage manque, et la relecture se retrouverait vide sans
    /// qu'on ait rien supprimé.
    public nonisolated static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Captures", isDirectory: true)
    }

    /// Le journal courant, du plus récent au plus ancien.
    public func captures() -> [Capture] {
        CaptureLog.sorted(loadIfNeeded())
    }

    /// Ajoute une prise en tête et applique la borne du journal.
    ///
    /// Les miniatures évincées sont supprimées du disque dans le même passage :
    /// garder les fichiers orphelins ferait grossir le dossier sans limite
    /// alors que l'index, lui, est borné.
    @discardableResult
    public func add(_ capture: Capture, thumbnail: Data?) -> [Capture] {
        var current = loadIfNeeded()
        current = CaptureLog.adding(capture, to: current)

        if let thumbnail {
            try? thumbnail.write(to: thumbnailURL(for: capture.id), options: .atomic)
        }

        let kept = Set(current.map(\.id))
        for stale in existingThumbnails() where !kept.contains(stale) {
            try? FileManager.default.removeItem(at: thumbnailURL(for: stale))
        }

        entries = current
        persist()
        return CaptureLog.sorted(current)
    }

    /// Retire une prise et sa miniature.
    @discardableResult
    public func delete(id: String) -> [Capture] {
        var current = loadIfNeeded()
        guard current.contains(where: { $0.id == id }) else {
            return CaptureLog.sorted(current)
        }
        current = CaptureLog.removing(id: id, from: current)
        try? FileManager.default.removeItem(at: thumbnailURL(for: id))
        entries = current
        persist()
        return CaptureLog.sorted(current)
    }

    /// Les octets de la miniature, ou `nil` si le fichier a disparu.
    public func thumbnail(for id: String) -> Data? {
        try? Data(contentsOf: thumbnailURL(for: id))
    }

    /// Chemin de la miniature, pour les vues qui préfèrent une URL.
    public nonisolated func thumbnailURL(for id: String) -> URL {
        directory.appendingPathComponent("thumb-\(id).jpg")
    }

    // MARK: - Disque

    private func loadIfNeeded() -> [Capture] {
        if let entries { return entries }
        let loaded: [Capture]
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? decoder.decode([Capture].self, from: data) {
            loaded = decoded
        } else {
            // Index absent ou illisible : on repart à vide plutôt que de
            // propager une erreur qui bloquerait l'écran de relecture.
            loaded = []
        }
        entries = loaded
        return loaded
    }

    private func persist() {
        guard let entries, let data = try? encoder.encode(entries) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// Identifiants des miniatures réellement présentes sur le disque.
    private func existingThumbnails() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            guard name.hasPrefix("thumb-"), name.hasSuffix(".jpg") else { return nil }
            return String(name.dropFirst("thumb-".count).dropLast(".jpg".count))
        }
    }
}
