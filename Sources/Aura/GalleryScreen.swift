import AuraCore
import SwiftUI
import UIKit

/// La relecture : les prises de la session, groupées par jour.
///
/// Elle lit des miniatures écrites au déclenchement, pas la pellicule. Deux
/// raisons : l'app n'a que l'autorisation d'écriture sur la pellicule, et
/// relire les photos depuis là obligerait à demander l'accès complet à toute la
/// photothèque pour afficher ses propres images. La miniature, elle, est le
/// rendu exact de l'instant — preset appliqué — donc elle ne ment pas.
struct GalleryScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let store: CaptureStore
    /// Réapplique un rendu passé. L'écran caméra décide de ce qu'il fait d'un
    /// preset qui n'existe plus.
    let onApplyPreset: (String) -> Void

    @State private var captures: [Capture] = []
    @State private var thumbnails: [String: UIImage] = [:]
    @State private var open: Capture?
    @State private var pendingDeletion: Capture?
    @State private var isLoading = true

    private let columns = [
        GridItem(.flexible(), spacing: 3),
        GridItem(.flexible(), spacing: 3),
        GridItem(.flexible(), spacing: 3),
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackdrop()
                    .ignoresSafeArea()

                if isLoading {
                    ProgressView()
                        .tint(AuraTheme.gold)
                } else if captures.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .navigationTitle("Relecture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(AuraTheme.gold)
                }
            }
        }
        .foregroundStyle(AuraTheme.foreground(for: scheme))
        .task { await reload() }
        .fullScreenCover(item: $open) { capture in
            CaptureDetail(
                capture: capture,
                image: thumbnails[capture.id],
                onApply: {
                    open = nil
                    onApplyPreset(capture.presetID)
                    dismiss()
                },
                onDelete: {
                    open = nil
                    pendingDeletion = capture
                }
            )
        }
        .confirmationDialog(
            "Supprimer cette prise de la relecture ?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Supprimer", role: .destructive) {
                if let target = pendingDeletion {
                    Task { await delete(target) }
                }
                pendingDeletion = nil
            }
            Button("Annuler", role: .cancel) { pendingDeletion = nil }
        } message: {
            // Le fichier de la pellicule, lui, reste : la relecture ne range
            // que sa propre copie.
            Text("La photo reste dans la pellicule.")
        }
    }

    // MARK: - Grille

    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22, pinnedViews: []) {
                ForEach(groups, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(CaptureLog.dayTitle(group.day, calendar: calendar))
                                .font(.system(size: 15, weight: .regular, design: .serif))
                            Text("\(group.captures.count)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .opacity(0.4)
                            Spacer()
                        }
                        .padding(.horizontal, 14)

                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(group.captures) { capture in
                                tile(capture)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 28)
            .padding(.top, 8)
        }
    }

    private func tile(_ capture: Capture) -> some View {
        Button {
            open = capture
        } label: {
            Color.primary.opacity(0.06)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    if let image = thumbnails[capture.id] {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    // Le lecteur en incrustation : la seule chose qui distingue
                    // une photo d'une vidéo sur une vignette figée.
                    if capture.kind == .video {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Circle().fill(.black.opacity(0.45)))
                            .padding(6)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(capture.presetName), \(capture.timeLabel(calendar: calendar))")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 32, weight: .ultraLight))
                .opacity(0.4)
            Text("Aucune prise pour l'instant")
                .font(.system(size: 16, weight: .light, design: .serif))
            Text("Chaque photo garde ici son rendu, même après avoir changé d'ambiance.")
                .font(.system(size: 12))
                .opacity(0.5)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }

    // MARK: - Données

    private var calendar: Calendar { .current }

    private var groups: [(day: Date, captures: [Capture])] {
        CaptureLog.groupedByDay(captures, calendar: calendar)
    }

    /// Relit l'index puis les miniatures manquantes.
    ///
    /// Les miniatures ne sont chargées qu'une fois par identifiant : revenir
    /// sur l'écran ne redécode pas quarante JPEG.
    private func reload() async {
        captures = await store.captures()
        for capture in captures where thumbnails[capture.id] == nil {
            if let data = await store.thumbnail(for: capture.id),
               let image = UIImage(data: data) {
                thumbnails[capture.id] = image
            }
        }
        isLoading = false
    }

    private func delete(_ capture: Capture) async {
        captures = await store.delete(id: capture.id)
        thumbnails[capture.id] = nil
    }
}

/// Une prise en plein écran : l'image, ce qu'elle était, et ce qu'on peut en
/// faire.
private struct CaptureDetail: View {
    let capture: Capture
    let image: UIImage?
    let onApply: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer")

                    Spacer()

                    Button {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .regular))
                            .frame(width: 34, height: 34)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retirer de la relecture")
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 14)
                .padding(.top, 6)

                Spacer(minLength: 0)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.horizontal, 10)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 40, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.3))
                }

                Spacer(minLength: 0)

                VStack(spacing: 12) {
                    VStack(spacing: 3) {
                        Text(capture.presetName)
                            .font(.system(size: 18, weight: .regular, design: .serif))
                        Text(detailLine)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .opacity(0.5)
                    }

                    Button(action: onApply) {
                        Label("Reprendre ce rendu", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 14, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .padding(.horizontal, 40)
                }
                .foregroundStyle(.white)
                .padding(.bottom, 30)
                .padding(.top, 16)
            }
        }
        .statusBarHidden()
    }

    private var detailLine: String {
        let kind = capture.kind == .video ? "Vidéo" : "Photo"
        return "\(kind) · \(capture.timeLabel()) · \(capture.sizeLabel)"
    }
}
