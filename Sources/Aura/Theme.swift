import SwiftUI

/// Palette de la direction artistique Aura.
///
/// Deux mondes seulement, exactement comme la DA :
/// - sombre : noir `000000` → gris `696969`
/// - clair  : crème `F6F4F0` → doré `966D27`
///
/// Le texte suit le fond : crème sur sombre, noir sur clair.
enum AuraTheme {
    static let ink = Color(hex: 0x000000)
    static let cream = Color(hex: 0xF6F4F0)
    static let gold = Color(hex: 0x966D27)
    static let slate = Color(hex: 0x696969)

    /// Couleur de texte lisible sur le fond courant.
    static func foreground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? cream : ink
    }
}

extension Color {
    /// Couleur sRGB depuis un entier hexadécimal `0xRRGGBB`.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// Fond de l'application : le dégradé de la DA, dans le sens vertical.
struct AuraBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [AuraTheme.ink, AuraTheme.slate]
                : [AuraTheme.cream, AuraTheme.gold],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Le logotype « aura. », dans la couleur de texte du thème.
///
/// L'image source est un mot noir sur fond crème ; elle a été détourée en
/// crème transparent. Rendu en `template`, elle prend la couleur du thème :
/// crème sur le fond sombre, noir sur le fond crème. Sans ça, le mot
/// disparaîtrait en mode clair.
struct AuraWordmark: View {
    @Environment(\.colorScheme) private var scheme
    var height: CGFloat = 26

    var body: some View {
        Image("AuraWordmark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .foregroundStyle(AuraTheme.foreground(for: scheme))
            .accessibilityLabel("Aura")
    }
}
