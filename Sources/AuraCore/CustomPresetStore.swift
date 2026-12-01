import Foundation

/// Les ambiances créées par l'utilisateur, rangées en JSON dans les defaults.
///
/// Même philosophie que `PresetStore` : minuscule, sans dépendance, et
/// incapable de bloquer le démarrage — un JSON corrompu rend une liste vide au
/// lieu de planter. Un preset enregistré est un `AmbiancePreset` complet, donc
/// il traverse le même chemin de rendu que ceux livrés avec l'app.
///
/// Pas `Sendable` volontairement, comme `PresetStore` : `UserDefaults` ne l'est
/// pas, et le magasin s'utilise depuis l'acteur principal, au rythme des gestes.
public struct CustomPresetStore {
    /// Plafond volontaire : au-delà, la bande de presets devient une
    /// bibliothèque qu'on fait défiler, et le geste « une ambiance, une image »
    /// se perd. Vingt tient sur deux écrans de bande.
    public static let limit = 20

    private enum Key {
        static let presets = "aura.customPresets"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [AmbiancePreset] {
        guard let data = defaults.data(forKey: Key.presets),
              let decoded = try? JSONDecoder().decode([AmbiancePreset].self, from: data)
        else { return [] }
        // Un preset relu a pu être écrit par une version qui ignorait les
        // bornes : on le ramène dans les plages avant de le rendre.
        return decoded.map { $0.clamped() }
    }

    /// Insère ou remplace par identifiant, et rend la liste à jour.
    ///
    /// Au-delà de `limit`, l'ajout est ignoré : mieux vaut refuser une création
    /// que supprimer silencieusement l'ambiance de quelqu'un.
    @discardableResult
    public func save(_ preset: AmbiancePreset) -> [AmbiancePreset] {
        var all = load()
        let clean = preset.clamped()

        if let index = all.firstIndex(where: { $0.id == clean.id }) {
            all[index] = clean
        } else if all.count < Self.limit {
            all.append(clean)
        }
        write(all)
        return all
    }

    @discardableResult
    public func delete(id: String) -> [AmbiancePreset] {
        var all = load()
        all.removeAll { $0.id == id }
        write(all)
        return all
    }

    /// Renomme sans toucher aux réglages. Rend la liste à jour.
    @discardableResult
    public func rename(id: String, to name: String) -> [AmbiancePreset] {
        var all = load()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return all }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        all[index].name = trimmed.isEmpty ? all[index].name : trimmed
        write(all)
        return all
    }

    private func write(_ presets: [AmbiancePreset]) {
        guard let data = try? JSONEncoder().encode(presets) else { return }
        defaults.set(data, forKey: Key.presets)
    }
}
