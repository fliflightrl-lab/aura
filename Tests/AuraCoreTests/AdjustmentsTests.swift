import Foundation
import Testing
@testable import AuraCore

/// Le catalogue des réglages : ce que l'éditeur parcourt à la place de dix
/// curseurs écrits à la main. Une plage fausse ici, c'est un curseur qui
/// envoie le GPU hors bornes — donc on la vérifie contre le preset lui-même.
@Suite("Réglages de l'ambiance")
struct AdjustmentsTests {
    @Test("Les dix réglages du preset sont tous présents, une seule fois")
    func coversEveryField() {
        let ids = Adjustments.all.map(\.id)
        #expect(ids.count == 10)
        #expect(Set(ids).count == 10)
        #expect(Set(ids) == [
            "exposure", "contrast", "shadowLift", "highlightSoftness",
            "temperature", "tint", "saturation", "vignette", "grain", "halation",
        ])
    }

    @Test("Chaque neutre est dans sa plage")
    func neutralInRange() {
        for spec in Adjustments.all {
            #expect(spec.range.contains(spec.neutral), "\(spec.id)")
        }
    }

    @Test("Le neutre du catalogue est celui du preset neutre")
    func neutralMatchesIdentity() {
        // Si le catalogue et `AmbiancePreset.identity` divergeaient, « tout
        // remettre à zéro » ne rendrait pas l'image d'origine.
        for spec in Adjustments.all {
            #expect(spec.value(in: .identity) == spec.neutral, "\(spec.id)")
        }
    }

    @Test("Les plages du catalogue sont celles de `clamped()`")
    func rangesMatchClamping() {
        // Chaque borne, écrite par le catalogue, doit survivre à `clamped()`
        // sans bouger : sinon le curseur offrirait une valeur que le rendu
        // rabote en silence.
        for spec in Adjustments.all {
            for bound in [spec.range.lowerBound, spec.range.upperBound] {
                var preset = AmbiancePreset.identity
                spec.apply(bound, to: &preset)
                #expect(spec.value(in: preset.clamped()) == bound, "\(spec.id) @ \(bound)")
            }
        }
    }

    @Test("apply() borne ce qui dépasse")
    func applyClamps() {
        let spec = Adjustments.all.first { $0.id == "exposure" }!
        var preset = AmbiancePreset.identity
        spec.apply(99, to: &preset)
        #expect(preset.exposure == 2)
        spec.apply(-99, to: &preset)
        #expect(preset.exposure == -2)
    }

    @Test("Une valeur non finie retombe sur le neutre, jamais au GPU")
    func applyRejectsNonFinite() {
        for spec in Adjustments.all {
            for bad in [Double.nan, .infinity, -.infinity] {
                var preset = AmbiancePreset.identity
                spec.apply(spec.range.upperBound, to: &preset)
                spec.apply(bad, to: &preset)
                #expect(spec.value(in: preset) == spec.neutral, "\(spec.id) \(bad)")
            }
        }
    }

    @Test("Un réglage touché est détecté, et le reset l'éteint")
    func modifiedAndReset() {
        var preset = AmbiancePreset.identity
        #expect(Adjustments.modifiedCount(in: preset) == 0)

        let grain = Adjustments.all.first { $0.id == "grain" }!
        grain.apply(0.5, to: &preset)
        #expect(grain.isModified(in: preset))
        #expect(Adjustments.modifiedCount(in: preset) == 1)

        grain.reset(&preset)
        #expect(!grain.isModified(in: preset))
        #expect(Adjustments.modifiedCount(in: preset) == 0)
    }

    @Test("Tout remettre à zéro garde l'identité et le nom du preset")
    func resetKeepsIdentity() {
        var preset = AmbiancePreset(id: "maison-1", name: "Fin d'été")
        for spec in Adjustments.all { spec.apply(spec.range.upperBound, to: &preset) }
        #expect(Adjustments.modifiedCount(in: preset) > 0)

        let cleared = Adjustments.reset(preset)
        #expect(cleared.id == "maison-1")
        #expect(cleared.name == "Fin d'été")
        #expect(Adjustments.modifiedCount(in: cleared) == 0)
        #expect(cleared.isIdentity)
    }

    @Test("Chaque réglage n'écrit que dans son propre champ")
    func settingsAreIndependent() {
        for spec in Adjustments.all {
            var preset = AmbiancePreset.identity
            spec.apply(spec.range.upperBound, to: &preset)
            // Un seul réglage s'écarte du neutre : le bon.
            let moved = Adjustments.all.filter { $0.isModified(in: preset) }.map(\.id)
            #expect(moved == [spec.id], "\(spec.id) a bougé \(moved)")
        }
    }

    @Test("Les trois sections regroupent tous les réglages")
    func sectionsPartition() {
        var total = 0
        for section in AdjustmentSpec.Section.allCases {
            let specs = Adjustments.specs(in: section)
            #expect(!specs.isEmpty, "\(section.rawValue)")
            total += specs.count
        }
        #expect(total == Adjustments.all.count)
    }

    @Test("Les valeurs s'affichent avec leur unité")
    func displayFormats() {
        let byID = Dictionary(uniqueKeysWithValues: Adjustments.all.map { ($0.id, $0) })
        #expect(byID["temperature"]!.display(6500) == "6500 K")
        #expect(byID["grain"]!.display(0.5) == "50 %")
        #expect(byID["exposure"]!.display(0.25) == "+0.25")
        #expect(byID["exposure"]!.display(-1) == "-1.00")
    }
}

/// Les deux onglets du sélecteur, et ce qu'ils montrent.
@Suite("Sélecteur d'ambiances")
struct LibraryTabTests {
    private func entry(_ id: String) -> FilmPreset {
        FilmPreset(preset: AmbiancePreset(id: id, name: id), stock: "x", note: "y")
    }

    @Test("Il y a trois onglets, Ambiances puis Pellicules puis mood.camera")
    func threeTabs() {
        #expect(LibraryTab.allCases == [.ambiances, .films, .mood])
        #expect(LibraryTab.ambiances.title == "Ambiances")
        #expect(LibraryTab.films.title == "Pellicules")
        #expect(LibraryTab.mood.title == "mood.camera")
    }

    @Test("Un onglet ne montre que son contenu")
    func tabsAreSeparate() {
        let ambiances = [entry("a1"), entry("a2")]
        let films = [entry("f1")]
        let mood = [entry("m1")]

        let a = LibraryLayout.sections(for: .ambiances, ambiances: ambiances, films: films, mine: [], mood: mood)
        let f = LibraryLayout.sections(for: .films, ambiances: ambiances, films: films, mine: [], mood: mood)
        let m = LibraryLayout.sections(for: .mood, ambiances: ambiances, films: films, mine: [], mood: mood)

        #expect(LibraryLayout.flatten(a).map(\.id) == ["a1", "a2"])
        #expect(LibraryLayout.flatten(f).map(\.id) == ["f1"])
        #expect(LibraryLayout.flatten(m).map(\.id) == ["m1"])
    }

    @Test("« Mes ambiances » est une section de l'onglet Ambiances, pas un onglet")
    func mineLivesInAmbiances() {
        let sections = LibraryLayout.sections(
            for: .ambiances,
            ambiances: [entry("a1")], films: [entry("f1")], mine: [entry("m1")], mood: []
        )
        #expect(sections.map(\.id) == ["ambiances", "mine"])
        #expect(sections.last?.title == "Mes ambiances")
        #expect(sections.first?.title == nil)
    }

    @Test("Sans ambiance maison, aucune section vide n'apparaît")
    func noEmptySection() {
        let sections = LibraryLayout.sections(
            for: .ambiances, ambiances: [entry("a1")], films: [], mine: [], mood: []
        )
        #expect(sections.map(\.id) == ["ambiances"])

        let none = LibraryLayout.sections(for: .films, ambiances: [], films: [], mine: [entry("m1")], mood: [])
        #expect(none.isEmpty)

        let noMood = LibraryLayout.sections(for: .mood, ambiances: [], films: [], mine: [], mood: [])
        #expect(noMood.isEmpty)
    }

    @Test("Les ambiances maison n'apparaissent pas dans les onglets Pellicules ni mood.camera")
    func mineNotInFilms() {
        let films = LibraryLayout.sections(
            for: .films, ambiances: [], films: [entry("f1")], mine: [entry("m1")], mood: [entry("x")]
        )
        #expect(LibraryLayout.flatten(films).map(\.id) == ["f1"])

        let mood = LibraryLayout.sections(
            for: .mood, ambiances: [], films: [entry("f1")], mine: [entry("m1")], mood: [entry("x")]
        )
        #expect(LibraryLayout.flatten(mood).map(\.id) == ["x"])
    }

    @Test("L'onglet à ouvrir est celui du preset sélectionné")
    func tabContainingPreset() {
        let films = [entry("f1")]
        let mood = [entry("m1")]
        #expect(LibraryTab.containing(presetID: "f1", films: films, mood: mood) == .films)
        #expect(LibraryTab.containing(presetID: "m1", films: films, mood: mood) == .mood)
        #expect(LibraryTab.containing(presetID: "a1", films: films, mood: mood) == .ambiances)
        // Preset retiré : on retombe sur Ambiances.
        #expect(LibraryTab.containing(presetID: "disparu", films: films, mood: mood) == .ambiances)
    }

    @Test("La bibliothèque livrée remplit bien les trois onglets")
    func shippedLibraryFillsAllTabs() {
        for tab in LibraryTab.allCases {
            let sections = LibraryLayout.sections(
                for: tab,
                ambiances: PresetLibrary.ambiances,
                films: PresetLibrary.films,
                mine: [],
                mood: PresetLibrary.moodCamera
            )
            #expect(!LibraryLayout.flatten(sections).isEmpty, "\(tab.title)")
        }
    }
}