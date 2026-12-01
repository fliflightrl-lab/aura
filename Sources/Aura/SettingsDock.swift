import AuraCore
import SwiftUI

/// La barre de réglages du bas : cinq pastilles de verre, une par réglage.
///
/// Chaque appui fait avancer un réglage d'un cran, et la valeur courante se lit
/// sous la pastille. Pas de menu, pas de feuille : on règle sans quitter le
/// cadrage, ce qui est le seul intérêt d'avoir ces boutons sous le pouce.
///
/// Les pastilles sont circulaires (le cercle est le seul contour qui reste
/// lisible quand le verre se déforme) et groupées par une capsule discrète :
/// une barre, pas cinq boutons épars.
struct SettingsDock: View {
    @Binding var flash: FlashMode
    @Binding var timer: SelfTimer
    @Binding var ratio: FrameRatio
    @Binding var mirrorFront: Bool
    @Binding var compositionAids: Bool

    /// Le flash n'existe que sur la caméra arrière.
    let isFlashAvailable: Bool
    /// Le miroir ne concerne que l'aperçu avant.
    let isMirrorAvailable: Bool

    var body: some View {
        HStack(spacing: 6) {
            item(
                systemImage: flashSymbol,
                caption: flashCaption,
                isActive: flash != .off,
                isEnabled: isFlashAvailable,
                label: "Flash : \(flashCaption.lowercased())"
            ) {
                flash = flash.next
            }

            item(
                systemImage: "timer",
                caption: timer.label,
                isActive: timer.isEnabled,
                isEnabled: true,
                label: "Retardateur : \(timer.label)"
            ) {
                timer = timer.next
            }

            item(
                systemImage: "aspectratio",
                caption: ratio.title,
                isActive: ratio != .full,
                isEnabled: true,
                label: "Cadrage : \(ratio.title)"
            ) {
                ratio = ratio.next
            }

            item(
                systemImage: "arrow.left.arrow.right",
                caption: "MIROIR",
                isActive: mirrorFront,
                isEnabled: isMirrorAvailable,
                label: mirrorFront ? "Désactiver le miroir" : "Activer le miroir"
            ) {
                mirrorFront.toggle()
            }

            item(
                systemImage: "grid",
                caption: "GRILLE",
                isActive: compositionAids,
                isEnabled: true,
                label: compositionAids
                    ? "Masquer la grille et le niveau"
                    : "Afficher la grille et le niveau"
            ) {
                compositionAids.toggle()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(Capsule().fill(.primary.opacity(0.06)))
    }

    private func item(
        systemImage: String,
        caption: String,
        isActive: Bool,
        isEnabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(
                        isActive ? AuraTheme.gold : Color.primary.opacity(isEnabled ? 0.85 : 0.25)
                    )
                    .frame(width: 42, height: 42)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)

                Text(caption)
                    .font(.system(size: 8, weight: .semibold))
                    .tracking(0.4)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                    .opacity(isEnabled ? (isActive ? 0.85 : 0.45) : 0.2)
                    .frame(width: 46)
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private var flashSymbol: String {
        switch flash {
        case .off: "bolt.slash"
        case .auto: "bolt.badge.a"
        case .on: "bolt.fill"
        }
    }

    private var flashCaption: String {
        switch flash {
        case .off: "OFF"
        case .auto: "AUTO"
        case .on: "ON"
        }
    }
}
