import Foundation
import Testing
@testable import AuraCore

/// La mémoire de l'app : elle doit rendre l'état qu'on a laissé, et surtout ne
/// jamais confondre « jamais réglé » avec « réglé à faux ».
struct PresetStoreTests {
    private func makeStore() -> PresetStore {
        let suite = "aura.tests.\(UUID().uuidString)"
        // `#require` impossible dans un helper non-throwing : la suite est
        // créée par le test lui-même, elle existe toujours.
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        return PresetStore(defaults: defaults)
    }

    @Test func returnsFallbackWhenNothingSaved() {
        let store = makeStore()
        let fallback = PresetStore.State(presetID: "brume", compositionAids: true)
        #expect(store.load(fallback: fallback) == fallback)
    }

    @Test func roundTripsSavedState() {
        let store = makeStore()
        let state = PresetStore.State(presetID: "portra-400", compositionAids: false)
        store.save(state)
        #expect(store.load(fallback: .init(presetID: "autre")) == state)
    }

    @Test func falseIsNotConfusedWithUnset() {
        let store = makeStore()
        store.save(.init(presetID: "brume", compositionAids: false))

        // Le piège : `bool(forKey:)` rend `false` dans les deux cas. Si on
        // l'utilisait, un utilisateur qui a masqué la grille la retrouverait
        // au lancement suivant.
        let loaded = store.load(fallback: .init(presetID: "brume", compositionAids: true))
        #expect(loaded.compositionAids == false)
    }

    @Test func lastSaveWins() {
        let store = makeStore()
        store.save(.init(presetID: "brume", compositionAids: true))
        store.save(.init(presetID: "velvia-50", compositionAids: true))
        #expect(store.load(fallback: .init(presetID: "defaut")).presetID == "velvia-50")
    }
}
