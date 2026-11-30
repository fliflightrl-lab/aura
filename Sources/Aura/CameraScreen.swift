import AuraCore
import SwiftUI

/// Écran caméra : aperçu live avec le preset appliqué + sélecteur.
///
/// Sur simulateur / sans caméra, la source échoue proprement et l'écran
/// l'affiche, au lieu de rester noir sans explication.
struct CameraScreen: View {
    @State private var model: PreviewModel
    @State private var selected = StarterPresets.all[0]
    private let pipeline: CoreImagePipeline

    init() {
        let pipeline = CoreImagePipeline()
        self.pipeline = pipeline
        _model = State(initialValue: PreviewModel(source: CameraSource(), pipeline: pipeline))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MetalPreviewView(frame: model.latestFrame)
                .ignoresSafeArea()

            switch model.state {
            case .failed(let reason):
                failureOverlay(reason)
            default:
                EmptyView()
            }

            VStack {
                Spacer()
                presetPicker
            }
        }
        .task {
            model.start()
        }
        .onDisappear {
            model.stop()
        }
        .onChange(of: selected) { _, newValue in
            // Le preset est lu à chaque frame : le changement est immédiat.
            pipeline.preset = newValue
        }
    }

    // MARK: - Sélecteur

    private var presetPicker: some View {
        GlassEffectContainer(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(StarterPresets.all) { preset in
                        Button {
                            selected = preset
                        } label: {
                            Text(preset.name)
                                .font(.system(size: 15, weight: .medium, design: .serif))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            selected == preset ? .regular.tint(.white.opacity(0.25)).interactive()
                                               : .regular.interactive(),
                            in: .capsule
                        )
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .foregroundStyle(.white)
        .padding(.bottom, 24)
    }

    // MARK: - Erreur

    private func failureOverlay(_ reason: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.slash")
                .font(.system(size: 34, weight: .light))
            Text("Caméra indisponible")
                .font(.system(size: 20, weight: .light, design: .serif))
            Text(reason)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if reason.contains("permissionDenied") {
                Button("Ouvrir les Réglages") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.glassProminent)
            }
        }
        .foregroundStyle(.white)
    }
}