import CoreGraphics
import Testing
@testable import AuraCore

/// Les bornes du zoom : ce qui part vers le capteur ne doit jamais être
/// absurde. Un facteur invalide ou hors plage est un plantage qui attend son
/// tour, et ça se vérifie sans appareil.
@Suite("Zoom")
struct ZoomTests {
    @Test("Un facteur sous 1 remonte à 1")
    func floor() {
        #expect(Zoom.clamped(0.4, maxAvailable: 10) == 1)
        #expect(Zoom.clamped(-3, maxAvailable: 10) == 1)
        #expect(Zoom.clamped(0, maxAvailable: 10) == 1)
    }

    @Test("Le plafond maison s'applique même si le capteur va plus loin")
    func ceiling() {
        // Le capteur annonce couramment 100 : on n'en veut pas.
        #expect(Zoom.clamped(12, maxAvailable: 100) == Zoom.limit)
    }

    @Test("Un capteur plus limité garde son plafond")
    func deviceCeiling() {
        // Caméra avant : le maximum réel est plus bas que notre limite.
        #expect(Zoom.clamped(6, maxAvailable: 2) == 2)
    }

    @Test("Un maximum indisponible ne casse pas le zoom")
    func degenerateMaximum() {
        #expect(Zoom.clamped(3, maxAvailable: 0) == 1)
        #expect(Zoom.clamped(3, maxAvailable: -5) == 1)
        #expect(Zoom.clamped(3, maxAvailable: .nan) == 1)
        // Un maximum infini est un maximum inconnu : on ne devine pas un
        // plafond, on refuse simplement de zoomer plutôt que de risquer une
        // affectation hors bornes côté capture.
        #expect(Zoom.clamped(3, maxAvailable: .infinity) == 1)
    }

    @Test("Un facteur non fini retombe sur 1")
    func nonFinite() {
        #expect(Zoom.clamped(.nan, maxAvailable: 10) == 1)
        #expect(Zoom.clamped(.infinity, maxAvailable: 10) == 1)
        #expect(Zoom.clamped(-.infinity, maxAvailable: 10) == 1)
    }

    @Test("Le facteur rendu reste toujours dans les bornes")
    func alwaysInRange() {
        for raw in stride(from: -10.0, through: 10.0, by: 0.25) {
            let value = Zoom.clamped(CGFloat(raw), maxAvailable: 4)
            #expect(value >= 1 && value <= 4)
        }
    }

    @Test("Le libellé suit la convention des appareils photo")
    func label() {
        #expect(Zoom.label(1) == "1.0×")
        #expect(Zoom.label(2.5) == "2.5×")
    }
}
