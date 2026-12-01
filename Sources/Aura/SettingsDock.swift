import AuraCore
import SwiftUI

/// La barre latérale : cinq pastilles de verre, une par réglage.
///
/// Posée sur le bord de l'aperçu, elle remplace la bande d'outils du bas pour
/// laisser au cadre toute la hauteur de l'écran. Chaque appui fait avancer un
/// réglage d'un cran, et la valeur courante se lit sous la pastille.
///
/// Les pastilles restent circulaires : c'est le seul contour qui garde sa
/// lisibilité quand le verre se déforme.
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
        VStack(spacing: 4) {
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
                showsCaption: true,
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
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .background(Capsule().fill(.primary.opacity(0.06)))
    }

    private func item(
        systemImage: String,
        caption: String,
        isActive: Bool,
        isEnabled: Bool,
        showsCaption: Bool = false,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                // La valeur n'apparaît que quand le réglage est actif :
                // cinq libellés permanents transformeraient la barre en
                // panneau de réglages, ce qu'elle n'est pas.
                if isActive || showsCaption {
                    Text(caption)
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(0.3)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                        .opacity(isEnabled ? (isActive ? 0.9 : 0.5) : 0.2)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }

                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(
                        isActive ? AuraTheme.gold : Color.primary.opacity(isEnabled ? 0.85 : 0.25)
                    )
                    .frame(width: 40, height: 40)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .frame(height: 40)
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
