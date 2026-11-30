import CoreGraphics
import CoreImage
import Testing
@testable import AuraCore

/// Géométrie du recadrage : c'est le contrat WYSIWYG de l'app, donc c'est la
/// seule partie du chemin de capture qui se prouve sans caméra.
struct FrameCropTests {
    @Test func keepsExtentWhenAspectAlreadyMatches() {
        let extent = CGRect(x: 0, y: 0, width: 4032, height: 3024)
        let rect = FrameCrop.rect(aspect: 4.0 / 3.0, in: extent)
        #expect(rect == extent)
    }

    @Test func cropsSidesForWiderAspect() {
        let extent = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        let rect = FrameCrop.rect(aspect: 1, in: extent)
        #expect(rect == CGRect(x: 500, y: 0, width: 3000, height: 3000))
    }

    @Test func cropsHeightForTallerAspect() {
        let extent = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        let rect = FrameCrop.rect(aspect: 2, in: extent)
        #expect(rect == CGRect(x: 0, y: 500, width: 4000, height: 2000))
    }

    @Test func cropIsCentered() {
        let extent = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        let rect = FrameCrop.rect(aspect: 1, in: extent)
        let leftGap = rect.minX - extent.minX
        let rightGap = extent.maxX - rect.maxX
        #expect(leftGap == rightGap, "recadrage décentré : \(leftGap) vs \(rightGap)")
    }

    @Test func cropRespectsNonZeroOrigin() {
        let extent = CGRect(x: 100, y: 50, width: 4000, height: 3000)
        let rect = FrameCrop.rect(aspect: 1, in: extent)
        #expect(rect.minX >= extent.minX)
        #expect(rect.maxX <= extent.maxX)
        #expect(rect.minY == extent.minY)
        #expect(rect.maxY == extent.maxY)
    }

    @Test func absurdAspectKeepsWholeImage() {
        let extent = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        for bad in [CGFloat(0), -2, .infinity, .nan] {
            #expect(
                FrameCrop.rect(aspect: bad, in: extent) == extent,
                "un rapport absurde (\(bad)) ne doit jamais rogner"
            )
        }
    }

    @Test func cropsImageAndNormalisesOrigin() {
        let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4000, height: 3000))
        let cropped = image.cropped(aspect: 1)
        #expect(cropped.extent == CGRect(x: 0, y: 0, width: 3000, height: 3000))
    }
}
