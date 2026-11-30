import SwiftUI

struct ContentView: View {
    var body: some View {
        ZStack {
            // Fond volontairement neutre : le rendu d'ambiance viendra par-dessus.
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                Text("Aura")
                    .font(.system(size: 44, weight: .light, design: .serif))
                    .foregroundStyle(.white)

                Text("squelette Phase 1")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))

                glassProbe
            }
        }
    }

    /// Sonde Liquid Glass : confirme que la cible iOS 26 compile et rend.
    /// À supprimer dès que l'UI réelle existe.
    private var glassProbe: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(spacing: 16) {
                Image(systemName: "camera.aperture")
                    .frame(width: 56, height: 56)
                    .font(.system(size: 24))
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))

                Text("iOS 26")
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .foregroundStyle(.white)
    }
}

#Preview {
    ContentView()
}