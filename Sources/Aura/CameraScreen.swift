import AuraCore
import SwiftUI

/// Écran caméra : aperçu live avec le preset appliqué, sélecteur en verre,
/// grille et niveau désactivables.
///
/// Sur simulateur / sans caméra, la source échoue proprement et l'écran
/// l'affiche, au lieu de rester noir sans explication.
struct CameraScreen: View {
    @Environment(\.colorScheme) private var scheme

    @State private var model: PreviewModel
    @State private var level = LevelModel()
    @State private var group: PresetGroup = .ambiances
    @State private var selected: FilmPreset = PresetLibrary.initial
    @State private var compositionAids = true

    private let pipeline: CoreImagePipeline

    init() {
        let pipeline = CoreImagePipeline()
        self.pipeline = pipeline
        _model = State(initialValue: PreviewModel(source: CameraSource(), pipeline: pipeline))
    }

    var body: some View {
        ZStack {
            AuraBackdrop()
                .ignoresSafeArea()

            MetalPreviewView(frame: model.latestFrame)
                .ignoresSafeArea()

            CompositionOverlay(
                isEnabled: compositionAids,
                roll: level.roll,
                isLevelValid: level.isMeasurementValid
            )

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomBar
            }

            if case .failed(let reason) = model.state {
                failureOverlay(reason)
            }
        }
        .foregroundStyle(AuraTheme.foreground(for: scheme))
        .task {
            model.start()
            level.start()
        }
        .onDisappear {
            model.stop()
            level.stop()
        }
        .onChange(of: selected) { _, newValue in
            // Le preset est lu à chaque frame : le changement est immédiat.
            pipeline.preset = newValue.preset
        }
    }

    // MARK: - Haut de l'écran

    private var topBar: some View {
        HStack {
            AuraWordmark(height: 20)

            Spacer()

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    compositionAids.toggle()
                }
            } label: {
                Image(systemName: "grid")
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 38, height: 38)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .opacity(compositionAids ? 1 : 0.4)
            .accessibilityLabel(
                compositionAids
                    ? "Masquer la grille et le niveau"
                    : "Afficher la grille et le niveau"
            )
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    // MARK: - Barre du bas

    private var bottomBar: some View {
        VStack(spacing: 13) {
            header

            groupSwitch
            presetStrip
        }
        .padding(.top, 16)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var header: some View {
        VStack(spacing: 3) {
            Text(selected.name)
                .font(.system(size: 18, weight: .regular, design: .serif))

            Text(selected.stock.uppercased())
                .font(.system(size: 10, weight: .medium))
                .tracking(1.4)
                .opacity(0.5)

            Text(selected.note)
                .font(.system(size: 11, weight: .regular))
                .opacity(0.4)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 28)
                .padding(.horizontal, 24)
        }
    }

    private var groupSwitch: some View {
        HStack(spacing: 3) {
            ForEach(PresetGroup.allCases) { candidate in
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        group = candidate
                    }
                } label: {
                    Text(candidate.title)
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background {
                            if group == candidate {
                                Capsule().fill(.primary.opacity(0.14))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(.primary.opacity(0.05)))
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(PresetLibrary.presets(in: group)) { entry in
                    Button {
                        selected = entry
                    } label: {
                        Text(entry.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background {
                                Capsule().fill(
                                    .primary.opacity(selected == entry ? 0.17 : 0.05)
                                )
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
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
                .opacity(0.55)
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
        .padding(28)
    }
}
