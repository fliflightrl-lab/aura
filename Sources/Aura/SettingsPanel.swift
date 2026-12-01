import AuraCore
import SwiftUI

/// Les réglages de prise de vue qui ne méritent pas une place dans la barre :
/// retardateur, cadrage et miroir.
///
/// C'est ce que le bouton « Paramètre » de la barre du bas ouvre. Flash, grille
/// et niveau, eux, restent à portée de pouce en haut : ils se changent au fil
/// des photos, pas une fois par séance.
///
/// Les curseurs sont des boutons qui avancent d'un cran : un réglage photo ne
/// se règle pas plus finement qu'il ne s'utilise.
struct SettingsPanel: View {
    @Binding var timer: SelfTimer
    @Binding var ratio: FrameRatio
    @Binding var mirrorFront: Bool

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.secondary.opacity(0.4))
                .frame(width: 36, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 6)

            Text("Réglages")
                .font(.system(size: 16, weight: .regular, design: .serif))
                .padding(.bottom, 14)

            row(
                title: "Retardateur",
                value: timer.label,
                systemImage: "timer"
            ) {
                timer = timer.next
            }

            row(
                title: "Cadrage",
                value: ratio.title,
                systemImage: "aspectratio"
            ) {
                ratio = ratio.next
            }

            row(
                title: "Miroir de l'aperçu avant",
                value: mirrorFront ? "Activé" : "Désactivé",
                systemImage: "arrow.left.arrow.right",
                isActive: mirrorFront
            ) {
                mirrorFront.toggle()
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .presentationDetents([.height(320)])
        .presentationBackground(.ultraThinMaterial)
        .presentationDragIndicator(.hidden)
    }

    private func row(
        title: String,
        value: String,
        systemImage: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(isActive ? AuraTheme.gold : Color.primary.opacity(0.85))
                    .frame(width: 42, height: 42)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)

                Text(title)
                    .font(.system(size: 15, weight: .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(value)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .opacity(isActive ? 1 : 0.5)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
    }
}
