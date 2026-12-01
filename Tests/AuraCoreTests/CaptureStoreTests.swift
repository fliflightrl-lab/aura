import Foundation
import Testing
@testable import AuraCore

/// Le stockage des prises : ce qui survit à un redémarrage, et ce qui est
/// nettoyé du disque en même temps que l'index.
@Suite("Stockage des prises")
struct CaptureStoreTests {
    private func makeStore() throws -> (CaptureStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("aura-captures-\(UUID().uuidString)", isDirectory: true)
        return (try CaptureStore(directory: root), root)
    }

    private func capture(_ id: String, at date: Date = Date()) -> Capture {
        Capture(
            id: id, kind: .photo, date: date,
            presetName: "Brume", presetID: "brume",
            pixelSize: CGSize(width: 1080, height: 1440)
        )
    }

    @Test("Une prise ajoutée revient au chargement suivant")
    func persists() async throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        await store.add(capture("a"), thumbnail: Data([0xFF, 0xD8, 0xFF]))
        #expect(await store.captures().map(\.id) == ["a"])

        // Une seconde instance, comme après un redémarrage de l'app.
        let reopened = try CaptureStore(directory: root)
        #expect(await reopened.captures().map(\.id) == ["a"])
        #expect(await reopened.thumbnail(for: "a") == Data([0xFF, 0xD8, 0xFF]))
    }

    @Test("La miniature évincée est supprimée du disque")
    func evictionRemovesThumbnail() async throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        for index in 0...CaptureLog.limit {
            await store.add(capture("p\(index)"), thumbnail: Data([UInt8(index % 256)]))
        }

        let kept = await store.captures()
        #expect(kept.count == CaptureLog.limit)
        // La plus ancienne n'a plus de fichier : l'index est borné, le dossier aussi.
        #expect(await store.thumbnail(for: "p0") == nil)
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: "p0").path) == false)
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: "p\(CaptureLog.limit)").path))
    }

    @Test("Supprimer une prise retire aussi sa miniature")
    func deleteRemovesThumbnail() async throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        await store.add(capture("a"), thumbnail: Data([1]))
        await store.add(capture("b"), thumbnail: Data([2]))

        let remaining = await store.delete(id: "a")
        #expect(remaining.map(\.id) == ["b"])
        #expect(await store.thumbnail(for: "a") == nil)

        // Identifiant inconnu : rien ne change, rien ne casse.
        #expect(await store.delete(id: "zzz").map(\.id) == ["b"])
    }

    @Test("Sans miniature, l'entrée reste lisible")
    func entryWithoutThumbnail() async throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        await store.add(capture("a"), thumbnail: nil)
        #expect(await store.captures().count == 1)
        #expect(await store.thumbnail(for: "a") == nil)
    }

    @Test("Un index corrompu ne bloque pas l'écran de relecture")
    func corruptIndex() async throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("{ pas du json".utf8).write(to: root.appendingPathComponent("index.json"))
        #expect(await store.captures().isEmpty)

        // Et on peut réécrire par-dessus.
        await store.add(capture("a"), thumbnail: nil)
        #expect(await store.captures().map(\.id) == ["a"])
    }

    @Test("Le journal sort du plus récent au plus ancien")
    func newestFirst() async throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date()
        await store.add(capture("vieux", at: now.addingTimeInterval(-600)), thumbnail: nil)
        await store.add(capture("recent", at: now), thumbnail: nil)
        #expect(await store.captures().map(\.id) == ["recent", "vieux"])
    }
}
