import Foundation
import Testing
@testable import AuraCore

@Test func frameCarriesGeometry() {
    let frame = Frame(width: 4032, height: 3024, bytesPerRow: 4032 * 4, pixelData: Data())
    #expect(frame.width == 4032)
    #expect(frame.height == 3024)
}

@Test func twelveMegapixelRGBA8FitsMemoryBudget() {
    // Un buffer 12 MP en RGBA8 pèse ~46,5 Mo. Quatre passes = ~186 Mo.
    // Budget applicatif visé sur 6 Go de RAM : 2 Go. Marge confortable.
    let width = 4032, height = 3024, bytesPerPixel = 4
    let megabytes = Double(width * height * bytesPerPixel) / 1024 / 1024
    #expect(megabytes < 50)
    #expect(megabytes * 4 < 200)
}