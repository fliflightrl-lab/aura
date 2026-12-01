import Foundation
import Testing
@testable import AuraCore

@Test func presetIDsAreUnique() {
    let ids = PresetLibrary.all.map(\.id)
    #expect(Set(ids).count == ids.count, "ids dupliqués : \(ids)")
}

@Test func everyPresetIsAlreadyWithinBounds() {
    for entry in PresetLibrary.all {
        #expect(
            entry.preset == entry.preset.clamped(),
            "\(entry.name) sort de ses bornes : \(entry.preset)"
        )
    }
}

@Test func everyPresetHasAReference() {
    for entry in PresetLibrary.all {
        #expect(!entry.stock.isEmpty, "\(entry.name) n'a pas de référence")
        #expect(!entry.note.isEmpty, "\(entry.name) n'a pas de description")
    }
}

@Test func initialPresetIsTheUntouchedImage() {
    #expect(PresetLibrary.initial.preset.isIdentity)
    #expect(PresetLibrary.initial.id == "identity")
}

@Test func groupsPartitionTheLibrary() {
    #expect(PresetLibrary.presets(in: .ambiances) == PresetLibrary.ambiances)
    #expect(PresetLibrary.presets(in: .films) == PresetLibrary.films)
    #expect(PresetLibrary.all.count == PresetLibrary.ambiances.count + PresetLibrary.films.count + PresetLibrary.moodCamera.count)
}

@Test func filmPresetsActuallyChangeTheImage() {
    for entry in PresetLibrary.films {
        #expect(!entry.preset.isIdentity, "\(entry.name) ne change rien à l'image")
    }
}
