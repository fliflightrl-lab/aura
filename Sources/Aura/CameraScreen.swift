import AuraCore
import SwiftUI
import UIKit

/// Écran caméra : aperçu live avec le preset appliqué, déclencheur photo ou
/// vidéo, sélecteur en verre, grille et niveau désactivables.
///
/// Le cadrage est le contrat de cette app : l'aperçu montre le rapport natif du
/// capteur (4:3), la photo est enregistrée à ce même rapport, et la vidéo aussi.
/// Ce qu'on voit est ce qu'on obtient, sans recadrage après coup.
///
/// Sur simulateur / sans caméra, la source échoue proprement et l'écran
/// l'affiche, au lieu de rester noir sans explication.
struct CameraScreen: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var camera: CameraSource
    @State private var model: PreviewModel
    @State private var level = LevelModel()
    @State private var group: PresetGroup = .ambiances
    @State private var selected: FilmPreset = PresetLibrary.initial
    @State private var compositionAids = true
    @State private var flash: FlashMode = .off
    @State private var isFrontCamera = false
    @State private var isCapturing = false
    @State private var shutterPulse = false
    @State private var banner: Banner?
    @State private var bannerTask: Task<Void, Never>?
    @State private var mode: CaptureMode = .photo
    @State private var isRecording = false
    @State private var recordingStart: Date?
    @State private var elapsed: TimeInterval = 0
    @State private var elapsedTask: Task<Void, Never>?
    @State private var customPresets: [AmbiancePreset] = []
    @State private var editorTarget: EditorTarget?
    @State private var focusRing: FocusRing?
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    @State private var magnifying = false
    @State private var showZoomHUD = false
    @State private var zoomTask: Task<Void, Never>?

    private let pipeline: CoreImagePipeline
    private let store = PresetStore()
    private let customStore = CustomPresetStore()

    private struct Banner: Equatable {
        let text: String
        let isError: Bool
    }

    /// Ce que l'éditeur d'ambiance a besoin de savoir en s'ouvrant.
    private struct EditorTarget: Identifiable {
        let id = UUID()
        let seed: AmbiancePreset
        let existing: Bool
    }

    /// Le cercle de mise au point, dans le repère de l'aperçu.
    private struct FocusRing: Identifiable {
        let id = UUID()
        let point: CGPoint
    }

    /// Durée maximale d'un plan, en secondes.
    ///
    /// Cinq minutes : assez pour une scène, assez court pour qu'un
    /// enregistrement oublié ne coûte ni la batterie ni le stockage.
    private static let maximumRecordingDuration: TimeInterval = 300

    /// Ce que fait le déclencheur : une photo, ou une vidéo filtrée.
    private enum CaptureMode: String, CaseIterable {
        case photo
        case video

        var title: String {
            switch self {
            case .photo: "PHOTO"
            case .video: "VIDÉO"
            }
        }
    }

    init() {
        let pipeline = CoreImagePipeline()
        let camera = CameraSource()
        self.pipeline = pipeline
        _camera = State(initialValue: camera)
        _model = State(initialValue: PreviewModel(source: camera, pipeline: pipeline))
    }

    var body: some View {
        ZStack {
            AuraBackdrop()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                preview
                Spacer(minLength: 6)
                modeSwitch
                shutterRow
                bottomBar
            }

            if case .failed(let reason) = model.state {
                failureOverlay(reason)
            }
        }
        .foregroundStyle(AuraTheme.foreground(for: scheme))
        .task { await restore() }
        .onDisappear {
            model.stop()
            level.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.start()
                level.start()
            case .background:
                // Laisser une session caméra tourner en arrière-plan vide la
                // batterie et iOS finit par la tuer. On clôt l'enregistrement
                // AVANT d'arrêter la session : après, plus aucune frame.
                Task {
                    await stopVideo()
                    model.stop()
                    level.stop()
                }
            default:
                break
            }
        }
        .onChange(of: selected) { _, newValue in
            // Le preset est lu à chaque frame : le changement est immédiat,
            // y compris pendant un enregistrement.
            pipeline.preset = newValue.preset
            persist()
        }
        .onChange(of: compositionAids) { _, _ in persist() }
        .sheet(item: $editorTarget) { target in
            AmbianceEditor(
                snapshot: model.rawFrame,
                seed: target.seed,
                existing: target.existing,
                onSave: { saveCustom($0) },
                onDelete: deleteAction(for: target)
            )
        }
    }

    // MARK: - Aperçu

    /// Rapport de forme réel du flux. Il sert à la fois à dimensionner la vue
    /// et à recadrer la photo : une seule source de vérité pour les deux.
    private var previewAspect: CGFloat {
        guard let frame = model.latestFrame, frame.height > 0 else { return 4.0 / 3.0 }
        return CGFloat(frame.width) / CGFloat(frame.height)
    }

    private var preview: some View {
        ZStack {
            MetalPreviewView(frame: model.latestFrame)

            CompositionOverlay(
                isEnabled: compositionAids,
                roll: level.roll,
                isLevelValid: level.isMeasurementValid
            )
        }
        .aspectRatio(previewAspect, contentMode: .fit)
        .clipped()
        // L'appui vit sur une couche transparente : la vue Metal n'a pas de
        // geste propre, et le cadrage de l'aperçu est déjà la bonne géométrie.
        .overlay {
            GeometryReader { geometry in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        focus(at: location, in: geometry.size)
                    }
                    .simultaneousGesture(magnification)
            }
        }
        .overlay(alignment: .bottom) {
            if showZoomHUD {
                Text(Zoom.label(zoom))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 10)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let focusRing {
                focusRingView(focusRing)
            }
        }
        .overlay(alignment: .top) {
            if let banner {
                bannerView(banner)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    /// Le cercle de mise au point : il montre où l'appui a été pris. Sans lui,
    /// un appui sans effet visible se lit comme un appui perdu.
    private func focusRingView(_ ring: FocusRing) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(AuraTheme.gold, lineWidth: 1.4)
            .frame(width: 66, height: 66)
            .position(ring.point)
            .transition(.scale(scale: 1.4).combined(with: .opacity))
            .allowsHitTesting(false)
    }

    /// Pincement à deux doigts : zoom numérique, dans le flux.
    ///
    /// Le facteur de départ est mémorisé au premier changement, sinon chaque
    /// mise à jour repartirait de la valeur courante et le zoom s'emballerait.
    private var magnification: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if !magnifying {
                    magnifying = true
                    zoomBase = zoom
                }
                applyZoom(zoomBase * value.magnification)
            }
            .onEnded { _ in
                magnifying = false
                zoomBase = zoom
                scheduleZoomHUDHide()
            }
    }

    private func applyZoom(_ raw: CGFloat) {
        let next = Zoom.clamped(raw, maxAvailable: camera.maximumZoomFactor)
        guard next != zoom else { return }
        zoom = next
        camera.setZoom(next)
        withAnimation(.easeOut(duration: 0.12)) { showZoomHUD = true }
        scheduleZoomHUDHide()
    }

    private func resetZoom() {
        zoom = 1
        zoomBase = 1
        camera.setZoom(1)
        showZoomHUD = false
    }

    private func scheduleZoomHUDHide() {
        zoomTask?.cancel()
        zoomTask = Task {
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { showZoomHUD = false }
        }
    }

    /// Met au point là où on a touché.
    ///
    /// Le cercle disparaît tout seul, et seulement s'il s'agit encore du
    /// dernier appui : un second appui ne doit pas être effacé par la minuterie
    /// du premier.
    private func focus(at location: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        camera.focus(at: CGPoint(x: location.x / size.width, y: location.y / size.height))
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()

        let ring = FocusRing(point: location)
        withAnimation(.easeOut(duration: 0.14)) { focusRing = ring }

        Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard focusRing?.id == ring.id else { return }
            withAnimation(.easeIn(duration: 0.3)) { focusRing = nil }
        }
    }

    private func bannerView(_ banner: Banner) -> some View {
        HStack(spacing: 7) {
            Image(systemName: banner.isError ? "exclamationmark.triangle" : "checkmark")
                .font(.system(size: 11, weight: .semibold))
            Text(banner.text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    // MARK: - Haut de l'écran

    private var topBar: some View {
        HStack {
            AuraWordmark(height: 20)

            Spacer()

            if isRecording {
                HStack(spacing: 5) {
                    Circle()
                        .fill(.red)
                        .frame(width: 7, height: 7)
                    Text(elapsedLabel)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(.primary.opacity(0.08)))
                .padding(.trailing, 6)
                .accessibilityLabel("Enregistrement en cours, \(elapsedLabel)")
            }

            if model.millisecondsPerFrame > 0 {
                // Instrument de mise au point, pas décoration : c'est la seule
                // mesure du coût réel du grain sur l'A15. À retirer quand les
                // presets seront calés.
                Text(String(format: "%.0f ms", model.millisecondsPerFrame))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .opacity(0.35)
                    .padding(.trailing, 4)
            }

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

    // MARK: - Mode

    private var modeSwitch: some View {
        HStack(spacing: 2) {
            ForEach(CaptureMode.allCases, id: \.self) { candidate in
                Button {
                    withAnimation(.snappy(duration: 0.18)) { mode = candidate }
                } label: {
                    Text(candidate.title)
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.0)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5)
                        .background {
                            if mode == candidate {
                                Capsule().fill(.primary.opacity(0.16))
                            }
                        }
                }
                .buttonStyle(.plain)
                .disabled(isRecording)
                .opacity(isRecording && mode != candidate ? 0.3 : 1)
            }
        }
        .padding(3)
        .background(Capsule().fill(.primary.opacity(0.05)))
        .padding(.bottom, 2)
        .accessibilityLabel("Mode de capture")
    }

    // MARK: - Déclencheur

    private var shutterRow: some View {
        HStack {
            glassButton(
                systemImage: flashSymbol,
                isActive: flash != .off,
                isEnabled: mode == .photo && !isFrontCamera,
                label: mode == .photo ? "Flash : \(flashLabel)" : "Flash indisponible en vidéo"
            ) {
                flash = flash.next
                camera.setFlash(flash)
            }

            Spacer()

            shutterButton

            Spacer()

            glassButton(
                systemImage: "arrow.triangle.2.circlepath.camera",
                isActive: isFrontCamera,
                isEnabled: !isRecording,
                label: "Changer de caméra"
            ) {
                Task { await switchCamera() }
            }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 10)
    }

    private var shutterButton: some View {
        Button {
            switch mode {
            case .photo:
                capture()
            case .video:
                if isRecording {
                    Task { await stopVideo() }
                } else {
                    startVideo()
                }
            }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.primary.opacity(0.9), lineWidth: 2.5)
                    .frame(width: 68, height: 68)

                if mode == .video {
                    // Le carré rouge est le signal universel du « ça tourne ».
                    RoundedRectangle(cornerRadius: isRecording ? 5 : 27, style: .continuous)
                        .fill(.red)
                        .frame(
                            width: isRecording ? 28 : 54,
                            height: isRecording ? 28 : 54
                        )
                } else {
                    Circle()
                        .fill(.primary.opacity(isCapturing ? 0.4 : 0.92))
                        .frame(width: 56, height: 56)
                        .scaleEffect(shutterPulse ? 0.84 : 1)
                }
            }
            .frame(width: 76, height: 76)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(isCapturing)
        .animation(.snappy(duration: 0.22), value: isRecording)
        .accessibilityLabel(accessibilityShutterLabel)
    }

    private var accessibilityShutterLabel: String {
        switch (mode, isRecording) {
        case (.photo, _): "Prendre une photo"
        case (.video, true): "Arrêter l'enregistrement"
        case (.video, false): "Démarrer un enregistrement"
        }
    }

    private var elapsedLabel: String {
        let total = Int(elapsed)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var flashSymbol: String {
        switch flash {
        case .off: "bolt.slash"
        case .auto: "bolt.badge.a"
        case .on: "bolt.fill"
        }
    }

    private var flashLabel: String {
        switch flash {
        case .off: "désactivé"
        case .auto: "automatique"
        case .on: "activé"
        }
    }

    private func glassButton(
        systemImage: String,
        isActive: Bool,
        isEnabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .regular))
                .frame(width: 42, height: 42)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .opacity(isEnabled ? (isActive ? 1 : 0.55) : 0.2)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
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
            HStack(spacing: 7) {
                Text(selected.name)
                    .font(.system(size: 18, weight: .regular, design: .serif))

                // Modifier une ambiance maison se fait là où on lit son nom.
                if let custom = selectedCustom {
                    Button {
                        editorTarget = EditorTarget(seed: custom, existing: true)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 26, height: 26)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .opacity(0.5)
                    .accessibilityLabel("Modifier l'ambiance \(custom.name)")
                }
            }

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
            ForEach(visibleGroups) { candidate in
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

    /// « Mes ambiances » n'apparaît qu'une fois la première créée : un onglet
    /// vide au premier lancement n'apprend rien à personne.
    private var visibleGroups: [PresetGroup] {
        customPresets.isEmpty ? [.ambiances, .films] : PresetGroup.allCases
    }

    private var visiblePresets: [FilmPreset] {
        group == .mine
            ? customPresets.map(PresetLibrary.entry(for:))
            : PresetLibrary.presets(in: group)
    }

    /// L'ambiance maison sélectionnée, s'il y en a une.
    private var selectedCustom: AmbiancePreset? {
        customPresets.first { $0.id == selected.id }
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(visiblePresets) { entry in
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

                // La création vit au bout de la bande : on part de ce qu'on
                // regarde, pas d'un formulaire vierge.
                Button {
                    editorTarget = EditorTarget(seed: selected.preset, existing: false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("Créer")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Créer une ambiance à partir de \(selected.name)")
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Photo

    private func capture() {
        guard !isCapturing else { return }
        isCapturing = true
        pulseShutter()

        let aspect = previewAspect
        let pipeline = self.pipeline
        let camera = self.camera

        Task {
            defer { isCapturing = false }
            do {
                let photo = try await camera.capturePhoto()
                // Le rendu 12 MP et l'encodage JPEG bloqueraient le main
                // thread une fraction de seconde : on les sort de l'acteur.
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try pipeline.captureJPEG(from: photo.pixelBuffer, croppedTo: aspect)
                }.value
                try await PhotoLibrarySaver.save(jpeg: jpeg)
                show(Banner(text: "Photo enregistrée", isError: false))
            } catch {
                show(Banner(text: message(for: error), isError: true))
            }
        }
    }

    private func pulseShutter() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        withAnimation(.easeOut(duration: 0.08)) { shutterPulse = true }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.easeIn(duration: 0.18)) { shutterPulse = false }
        }
    }

    // MARK: - Vidéo

    private func startVideo() {
        guard !isRecording else { return }
        isRecording = true
        pulseShutter()

        let pipeline = self.pipeline
        let camera = self.camera

        Task {
            do {
                // Le rendu passe par le même preset que l'aperçu et la photo :
                // une seule chaîne, donc un seul rendu à maintenir.
                _ = try await camera.startRecording { source, destination in
                    pipeline.render(source, croppedTo: nil, into: destination)
                    return true
                }
                recordingStart = Date()
                elapsed = 0
                startElapsedClock()
            } catch {
                isRecording = false
                show(Banner(text: message(for: error), isError: true))
            }
        }
    }

    private func stopVideo() async {
        guard isRecording else { return }
        isRecording = false
        elapsedTask?.cancel()
        elapsedTask = nil
        recordingStart = nil

        let camera = self.camera
        do {
            let url = try await camera.stopRecording()
            try await PhotoLibrarySaver.save(video: url)
            try? FileManager.default.removeItem(at: url)
            show(Banner(text: "Vidéo enregistrée", isError: false))
        } catch {
            show(Banner(text: message(for: error), isError: true))
        }
        elapsed = 0
    }

    private func startElapsedClock() {
        elapsedTask?.cancel()
        elapsedTask = Task {
            while !Task.isCancelled {
                if let recordingStart {
                    elapsed = Date().timeIntervalSince(recordingStart)
                }
                // Un enregistrement oublié remplirait le stockage et viderait
                // la batterie sans que personne ne s'en aperçoive.
                if elapsed >= Self.maximumRecordingDuration {
                    await stopVideo()
                    show(Banner(text: "Vidéo enregistrée · 5 min maximum", isError: false))
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    // MARK: - Caméra

    private func switchCamera() async {
        do {
            try await camera.switchCamera()
            isFrontCamera = camera.isUsingFrontCamera
            // Le zoom appartient à l'appareil : après une bascule, on repart
            // de 1, sinon l'indicateur mentirait sur ce que le capteur fait.
            resetZoom()
            if isFrontCamera, flash != .off {
                // La caméra avant n'a pas de flash : garder l'intention
                // affichée allumée serait un mensonge.
                flash = .off
                camera.setFlash(.off)
            }
        } catch {
            show(Banner(text: message(for: error), isError: true))
        }
    }

    private func message(for error: Error) -> String {
        if let save = error as? PhotoLibrarySaver.SaveError {
            return save.errorDescription ?? "Enregistrement impossible"
        }
        if let source = error as? FrameSourceError {
            return switch source {
            case .cameraUnavailable: "Caméra introuvable"
            case .permissionDenied: "Accès caméra refusé"
            case .configurationFailed(let reason): reason
            case .decodeFailed(let reason): reason
            case .captureUnavailable: "Capture indisponible sur cet appareil"
            case .captureFailed(let reason): reason
            }
        }
        return error.localizedDescription
    }

    private func show(_ banner: Banner) {
        withAnimation(.snappy(duration: 0.2)) { self.banner = banner }
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { self.banner = nil }
        }
    }

    // MARK: - Mémoire

    private func restore() async {
        customPresets = customStore.load()

        let saved = store.load(
            fallback: .init(presetID: PresetLibrary.initial.id, compositionAids: true)
        )
        if let match = PresetLibrary.all.first(where: { $0.id == saved.presetID }) {
            selected = match
            pipeline.preset = match.preset
            group = PresetGroup.allCases.first {
                PresetLibrary.presets(in: $0).contains { $0.id == match.id }
            } ?? .ambiances
        } else if let custom = customPresets.first(where: { $0.id == saved.presetID }) {
            // Une ambiance maison survit au relancement comme les autres.
            selected = PresetLibrary.entry(for: custom)
            pipeline.preset = custom
            group = .mine
        }
        compositionAids = saved.compositionAids

        model.start()
        level.start()
    }

    private func persist() {
        store.save(.init(presetID: selected.id, compositionAids: compositionAids))
    }

    // MARK: - Ambiances maison

    /// La suppression n'est offerte que sur une ambiance déjà enregistrée.
    private func deleteAction(for target: EditorTarget) -> (() -> Void)? {
        guard target.existing else { return nil }
        return { deleteCustom(id: target.seed.id) }
    }

    private func saveCustom(_ preset: AmbiancePreset) {
        customPresets = customStore.save(preset)
        group = .mine
        // Passer par `selected` plutôt que d'écrire le pipeline : c'est le même
        // chemin que pour les presets livrés, donc le même rendu et la même
        // persistance.
        selected = PresetLibrary.entry(for: preset)
        show(Banner(text: "Ambiance enregistrée", isError: false))
    }

    private func deleteCustom(id: String) {
        customPresets = customStore.delete(id: id)
        if selected.id == id {
            selected = PresetLibrary.initial
        }
        if customPresets.isEmpty {
            group = .ambiances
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
