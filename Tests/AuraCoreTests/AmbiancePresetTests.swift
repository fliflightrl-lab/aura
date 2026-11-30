import Foundation
import Testing
@testable import AuraCore

@Test func identityPresetIsIdentity() {
    #expect(AmbiancePreset.identity.isIdentity)
}

@Test func anyChangedSettingBreaksIdentity() {
    var p = AmbiancePreset.identity
    p.grain = 0.3
    #expect(!p.isIdentity)
}

@Test func clampingBoundsOutOfRangeValues() {
    let wild = AmbiancePreset(
        id: "wild", name: "Wild",
        exposure: 99, temperature: 100, saturation: -5, contrast: 9,
        vignette: 7, grain: -1
    ).clamped()
    #expect(wild.exposure == 2)
    #expect(wild.temperature == 2500)
    #expect(wild.saturation == 0)
    #expect(wild.contrast == 1.5)
    #expect(wild.vignette == 1)
    #expect(wild.grain == 0)
}

@Test func nonFiniteValuesFallBackToNeutral() {
    let broken = AmbiancePreset(
        id: "nan", name: "NaN",
        exposure: .nan, temperature: .infinity, saturation: -.infinity, contrast: .nan
    ).clamped()
    #expect(broken.exposure == 0)
    #expect(broken.temperature == 6500)   // neutre, pas le milieu de la plage
    #expect(broken.saturation == 1)
    #expect(broken.contrast == 1)
    #expect(broken.isIdentity)
}

@Test func presetSurvivesJSONRoundTrip() throws {
    let original = AmbiancePreset(
        id: "brume", name: "Brume",
        exposure: 0.3, temperature: 5200, saturation: 0.85,
        shadowLift: 0.4, vignette: 0.25, grain: 0.35, halation: 0.2
    )
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(AmbiancePreset.self, from: data)
    #expect(decoded == original)
}