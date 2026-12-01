import AuraCore
import SwiftUI

/// Éditeur d'ambiance : dix réglages, un arrêt sur image.
///
/// L'aperçu ne relance pas la caméra : il rend une seule frame brute, avec le
/// même `CIContext` que l'aperçu live. Pousser un curseur, c'est donc voir
/// exactement ce que le déclencheur produira — pas une approximation.
///
/// Une ambiance créée ici n'est pas un cas particulier : c'est un
/// `AmbiancePreset` complet, enregistré puis relu comme les presets livrés.
struct AmbianceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private let snapshot: Frame?
    private let existing: Bool
    private let onSave: (AmbiancePreset) -> Void
    private let onDelete: (() -> Void)?

    @State private var draft: AmbiancePreset
    @State private var name: String
    @State private var preview: CGImage?
    @State private var pipeline = CoreImagePipeline(previewMaxDimension: 640)

    /// - Parameters:
    ///   - snapshot: la dernière frame brute de la caméra. `nil` sur
    ///     simulateur : l'éditeur reste utilisable, sans aperçu.
    ///   - seed: le point de départ (preset courant, ou ambiance existante).
    ///   - existing: `true` si on modifie une ambiance déjà enregistrée.
    init(
        snapshot: Frame?,
        seed: AmbiancePreset,
        existing: Bool,
        onSave: @escaping (AmbiancePreset) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.existing = existing
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: seed.clamped())
        _name = State(initialValue: seed.name)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    previewPane
                    nameField

                    section("Lumière") {
                        sliderRow("Exposition", value: $draft.exposure, range: -2...2,
                                  display: String(format: "%+.2f", draft.exposure))
                        sliderRow("Ombres", value: $draft.shadowLift, range: 0...1,
                                  display: percent(draft.shadowLift))
                        sliderRow("Hautes lumières", value: $draft.highlightSoftness, range: 0...1,
                                  display: percent(draft.highlightSoftness))
                        sliderRow("Vignettage", value: $draft.vignette, range: 0...1,
                                  display: percent(draft.vignette))
                    }

                    section("Couleur") {
                        sliderRow("Température", value: $draft.temperature, range: 2500...9000,
                                  display: "\(Int(draft.temperature)) K")
                        sliderRow("Teinte", value: $draft.tint, range: -1...1,
                                  display: String(format: "%+.2f", draft.tint))
                        sliderRow("Saturation", value: $draft.saturation, range: 0...2,
                                  display: String(format: "%.2f", draft.saturation))
                        sliderRow("Contraste", value: $draft.contrast, range: 0.5...1.5,
                                  display: String(format: "%.2f", draft.contrast))
                    }

                    section("Grain") {
                        sliderRow("Grain", value: $draft.grain, range: 0...1,
                                  display: percent(draft.grain))
                        sliderRow("Halation", value: $draft.halation, range: 0...1,
                                  display: percent(draft.halation))
                    }

                    Button("Tout remettre à zéro") {
                        draft = AmbiancePreset(id: draft.id, name: draft.name)
                    }
                    .font(.system(size: 12))
                    .opacity(0.55)
                    .padding(.bottom, 8)
                }
                .padding(20)
            }
            .background { AuraBackdrop().ignoresSafeArea() }
            .navigationTitle(existing ? "Modifier l'ambiance" : "Nouvelle ambiance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                        .fontWeight(.semibold)
                }
                if existing {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Supprimer cette ambiance", role: .destructive) { remove() }
                    }
                }
            }
        }
        .foregroundStyle(AuraTheme.foreground(for: scheme))
        .task { render() }
        .onChange(of: draft) { _, _ in render() }
    }

    // MARK: - Aperçu

    private var previewPane: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.primary.opacity(0.06))

            if let preview {
                Image(decorative: preview, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "camera.metering.unknown")
                        .font(.system(size: 26, weight: .light))
                    Text("Aperçu indisponible sans caméra")
                        .font(.system(size: 11))
                }
                .opacity(0.4)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(snapshotAspect, contentMode: .fit)
    }

    private var snapshotAspect: CGFloat {
        guard let snapshot, snapshot.height > 0 else { return 4.0 / 3.0 }
        return CGFloat(snapshot.width) / CGFloat(snapshot.height)
    }

    // MARK: - Réglages

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOM")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.3)
                .opacity(0.45)

            TextField("Mon ambiance", text: $name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .font(.system(size: 16))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.primary.opacity(0.07))
                )
        }
    }

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.3)
                .opacity(0.45)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        display: String
    ) -> some View {
        VStack(spacing: 1) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                Text(display)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .opacity(0.5)
            }
            Slider(value: value, in: range)
                .tint(AuraTheme.gold)
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded())) %"
    }

    // MARK: - Rendu

    /// Un rendu par changement, à 640 px : quelques millisecondes, donc le
    /// curseur reste collé au doigt sans qu'on ait à temporiser.
    private func render() {
        guard let snapshot else { return }
        pipeline.preset = draft
        preview = pipeline.image(from: snapshot)
    }

    // MARK: - Actions

    private func save() {
        var output = draft.clamped()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        output.name = trimmed.isEmpty ? "Mon ambiance" : trimmed
        // Une ambiance créée depuis un preset livré hérite de son identifiant :
        // on en donne un nouveau, sinon elle écraserait l'originale.
        if !existing { output.id = UUID().uuidString }
        onSave(output)
        dismiss()
    }

    private func remove() {
        onDelete?()
        dismiss()
    }
}
