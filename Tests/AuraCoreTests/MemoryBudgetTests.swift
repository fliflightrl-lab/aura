import Testing

/// Budget mémoire mesuré sur iPhone 14 (6 Go de RAM, ~2 Go visés pour l'app).
/// Si ces seuils sautent, la chaîne de rendu doit être repensée avant de coder.
@Test func twelveMegapixelRGBA8FitsMemoryBudget() {
    let width = 4032, height = 3024, bytesPerPixel = 4
    let megabytes = Double(width * height * bytesPerPixel) / 1024 / 1024
    #expect(megabytes < 50)        // 1 buffer 12 MP ≈ 46,5 Mo
    #expect(megabytes * 4 < 200)   // 4 passes ≈ 186 Mo
}

@Test func previewFrameIsMuchSmallerThanCapture() {
    let preview = 1920.0 * 1080 * 4
    let capture = 4032.0 * 3024 * 4
    #expect(capture / preview > 5)  // l'aperçu 1080p coûte < 1/5 d'une capture
}