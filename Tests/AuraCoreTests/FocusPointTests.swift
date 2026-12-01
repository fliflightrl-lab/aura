import CoreGraphics
import Testing
@testable import AuraCore

/// La conversion appui → point d'intérêt.
///
/// C'est la seule partie de la mise au point qui se vérifie sans appareil : le
/// reste dépend du matériel. Ces tests fixent donc la convention de rotation
/// une bonne fois, pour qu'une refonte de l'aperçu ne la casse pas en silence.
@Suite("Mise au point")
struct FocusPointTests {
    @Test("Le centre de l'aperçu reste le centre")
    func centre() {
        let point = FocusPoint.devicePoint(fromPreview: CGPoint(x: 0.5, y: 0.5))
        #expect(abs(point.x - 0.5) < 1e-9)
        #expect(abs(point.y - 0.5) < 1e-9)
    }

    @Test("Un appui en haut à gauche tombe en bas à gauche du capteur")
    func topLeft() {
        // Rotation de 90° horaire : le coin haut-gauche de l'aperçu est le coin
        // bas-gauche de l'image capteur.
        let point = FocusPoint.devicePoint(fromPreview: CGPoint(x: 0, y: 0))
        #expect(point.x == 0)
        #expect(point.y == 1)
    }

    @Test("Un appui en bas à droite tombe en haut à droite du capteur")
    func bottomRight() {
        let point = FocusPoint.devicePoint(fromPreview: CGPoint(x: 1, y: 1))
        #expect(point.x == 1)
        #expect(point.y == 0)
    }

    @Test("Les quatre coins sont distincts deux à deux")
    func cornersAreDistinct() {
        let corners = [
            CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
            CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1),
        ].map(FocusPoint.devicePoint(fromPreview:))
        #expect(Set(corners.map { "\($0.x),\($0.y)" }).count == 4)
    }

    @Test("Un appui hors cadre est ramené sur le bord, pas rejeté")
    func clamps() {
        let point = FocusPoint.devicePoint(fromPreview: CGPoint(x: 1.4, y: -0.3))
        #expect(point.x == 0)
        #expect(point.y == 0)
    }

    @Test("La conversion reste dans le carré unité pour tout appui")
    func staysInUnitSquare() {
        for x in stride(from: -0.5, through: 1.5, by: 0.1) {
            for y in stride(from: -0.5, through: 1.5, by: 0.1) {
                let point = FocusPoint.devicePoint(fromPreview: CGPoint(x: x, y: y))
                #expect(point.x >= 0 && point.x <= 1)
                #expect(point.y >= 0 && point.y <= 1)
            }
        }
    }
}
