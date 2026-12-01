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

                    // Les curseurs viennent du catalogue `Adjustments` : ajouter un
                    // réglage à l'app n'oblige pas à toucher à cette vue.
                    ForEach(AdjustmentSpec.Section.allCases, id: \.self) { group in
                        section(group.rawValue) {
                            ForEach(Adjustments.specs(in: group)) { spec in
                                adjustmentRow(spec)
                            }
                        }
                    }

                    Button("Tout remettre à zéro") {
                        withAnimation(.snappy(duration: 0.18)) {
                            draft = Adjustments.reset(draft)
                        }
                    }
                    .font(.system(size: 12))
                    .opacity(modifiedCount == 0 ? 0.25 : 0.7)
                    .disabled(modifiedCount == 0)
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

    private var modifiedCount: Int { Adjustments.modifiedCount(in: draft) }

    /// Une rangée du catalogue : titre, valeur, curseur — et un appui sur le
    /// titre remet CE réglage au neutre, sans toucher aux autres.
    private func adjustmentRow(_ spec: AdjustmentSpec) -> some View {
        let binding = Binding<Double>(
            get: { spec.value(in: draft) },
            set: { spec.apply($0, to: &draft) }
        )
        let modified = spec.isModified(in: draft)
        let display = spec.display(binding.wrappedValue)

        return VStack(spacing: 1) {
            HStack {
                Button {
                    withAnimation(.snappy(duration: 0.15)) { spec.reset(&draft) }
                } label: {
                    HStack(spacing: 6) {
                        Text(spec.title)
                            .font(.system(size: 13))
                        if modified {
                            // Un point doré : ce réglage a été touché, et un
                            // appui le remet au neutre.
                            Circle()
                                .fill(AuraTheme.gold)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!modified)
                .accessibilityLabel(spec.title)
                .accessibilityHint(modified ? "Remet au neutre" : "")

                Spacer()
                Text(display)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .opacity(0.5)
            }
            Slider(value: binding, in: spec.range)
                .tint(AuraTheme.gold)
                .accessibilityLabel(spec.title)
                .accessibilityValue(display)
        }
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
