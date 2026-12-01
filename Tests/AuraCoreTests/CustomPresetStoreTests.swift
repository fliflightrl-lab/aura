import Foundation
import Testing
@testable import AuraCore

/// Les ambiances maison : écriture, relecture, remplacement, suppression.
///
/// Chaque test travaille dans une suite de `UserDefaults` à son nom, puis la
/// supprime : les defaults partagés du simulateur ne doivent jamais fuiter
/// d'un test à l'autre.
@Suite("Ambiances maison")
struct CustomPresetStoreTests {
    private func makeStore() -> (store: CustomPresetStore, defaults: UserDefaults, suite: String) {
        let suite = "aura.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (CustomPresetStore(defaults: defaults), defaults, suite)
    }

    private var sample: AmbiancePreset {
        AmbiancePreset(
            id: "maison-1",
            name: "Fin d'été",
            exposure: 0.4,
            temperature: 7200,
            tint: 0.1,
            saturation: 1.2,
            contrast: 1.1,
            shadowLift: 0.3,
            highlightSoftness: 0.25,
            vignette: 0.35,
            grain: 0.5,
            halation: 0.2
        )
    }

    @Test("Un magasin neuf est vide")
    func emptyAtStart() {
        let (store, defaults, suite) = makeStore()
        #expect(store.load().isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Aller-retour complet : tous les réglages survivent")
    func roundTrip() {
        let (store, defaults, suite) = makeStore()
        store.save(sample)
        let loaded = store.load()
        #expect(loaded.count == 1)
        #expect(loaded.first == sample)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Enregistrer deux fois le même identifiant remplace, sans doublon")
    func replaceById() {
        let (store, defaults, suite) = makeStore()
        store.save(sample)
        var edited = sample
        edited.name = "Fin d'été II"
        edited.grain = 0.9
        let list = store.save(edited)
        #expect(list.count == 1)
        #expect(list.first?.name == "Fin d'été II")
        #expect(list.first?.grain == 0.9)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Deux identifiants différents coexistent")
    func appendSecond() {
        let (store, defaults, suite) = makeStore()
        store.save(sample)
        var second = sample
        second.id = "maison-2"
        second.name = "Aube"
        let list = store.save(second)
        #expect(list.map(\.id) == ["maison-1", "maison-2"])
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("La suppression retire l'entrée et laisse les autres")
    func delete() {
        let (store, defaults, suite) = makeStore()
        store.save(sample)
        var second = sample
        second.id = "maison-2"
        store.save(second)

        let list = store.delete(id: "maison-1")
        #expect(list.map(\.id) == ["maison-2"])
        #expect(store.load().map(\.id) == ["maison-2"])
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Supprimer un identifiant absent ne casse rien")
    func deleteMissing() {
        let (store, defaults, suite) = makeStore()
        store.save(sample)
        let list = store.delete(id: "inconnu")
        #expect(list.count == 1)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Le renommage ne touche qu'au nom, et ignore un nom vide")
    func rename() {
        let (store, defaults, suite) = makeStore()
        store.save(sample)

        store.rename(id: "maison-1", to: "  Soir d'orage  ")
        #expect(store.load().first?.name == "Soir d'orage")

        store.rename(id: "maison-1", to: "   ")
        #expect(store.load().first?.name == "Soir d'orage")
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("L'enregistrement borne les réglages hors plage")
    func clampsOnSave() {
        let (store, defaults, suite) = makeStore()
        var wild = sample
        wild.exposure = 12
        wild.temperature = 40_000
        wild.saturation = -3
        wild.grain = 4

        let saved = store.save(wild).first
        #expect(saved?.exposure == 2)
        #expect(saved?.temperature == 9000)
        #expect(saved?.saturation == 0)
        #expect(saved?.grain == 1)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("La relecture borne un JSON écrit par une version sans bornes")
    func clampsOnLoad() {
        let (store, defaults, suite) = makeStore()
        var wild = sample
        wild.exposure = 99
        wild.tint = -8
        wild.vignette = 3

        let data = try! JSONEncoder().encode([wild])
        defaults.set(data, forKey: "aura.customPresets")

        let loaded = store.load().first
        #expect(loaded?.exposure == 2)
        #expect(loaded?.tint == -1)
        #expect(loaded?.vignette == 1)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Un JSON corrompu rend une liste vide au lieu de planter")
    func corruptData() {
        let (store, defaults, suite) = makeStore()
        defaults.set(Data("pas du json".utf8), forKey: "aura.customPresets")
        #expect(store.load().isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Le plafond refuse la création au-delà de la limite")
    func limit() {
        let (store, defaults, suite) = makeStore()
        for index in 0..<CustomPresetStore.limit {
            var preset = sample
            preset.id = "maison-\(index)"
            preset.name = "Ambiance \(index)"
            store.save(preset)
        }
        #expect(store.load().count == CustomPresetStore.limit)

        var overflow = sample
        overflow.id = "maison-de-trop"
        let list = store.save(overflow)
        #expect(list.count == CustomPresetStore.limit)
        #expect(!list.contains { $0.id == "maison-de-trop" })

        // Mais un remplacement existant passe encore : le plafond limite les
        // créations, pas les modifications.
        var edit = sample
        edit.id = "maison-0"
        edit.grain = 0.77
        #expect(store.save(edit).count == CustomPresetStore.limit)
        #expect(store.load().first?.grain == 0.77)
        defaults.removePersistentDomain(forName: suite)
    }
}
