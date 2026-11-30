import Foundation

/// Mémoire de l'app entre deux lancements.
///
/// Volontairement minuscule : le dernier preset et l'état des aides à la
/// composition. Rouvrir l'app sur le preset qu'on avait laissé, c'est ce qui
/// distingue un appareil photo d'une démo.
///
/// Un preset qui n'existe plus (renommé, retiré) retombe sur le défaut : la
/// mémoire ne doit jamais pouvoir bloquer le démarrage.
public struct PresetStore {
    public struct State: Equatable {
        public var presetID: String
        public var compositionAids: Bool

        public init(presetID: String, compositionAids: Bool = true) {
            self.presetID = presetID
            self.compositionAids = compositionAids
        }
    }

    private enum Key {
        static let preset = "aura.preset"
        static let aids = "aura.compositionAids"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load(fallback: State) -> State {
        let id = defaults.string(forKey: Key.preset) ?? fallback.presetID
        // `object(forKey:)` et pas `bool(forKey:)` : ce dernier rend `false`
        // aussi bien pour « jamais réglé » que pour « réglé à faux ».
        let aids = defaults.object(forKey: Key.aids) as? Bool ?? fallback.compositionAids
        return State(presetID: id, compositionAids: aids)
    }

    public func save(_ state: State) {
        defaults.set(state.presetID, forKey: Key.preset)
        defaults.set(state.compositionAids, forKey: Key.aids)
    }
}
