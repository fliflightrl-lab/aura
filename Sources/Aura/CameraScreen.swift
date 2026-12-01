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
    /// L'onglet ouvert par le carré : on rouvre là où on avait regardé.
    @State private var pickerTab: LibraryTab = .ambiances
    @State private var showPicker = false
    @State private var showGallery = false
    /// Le journal des prises. Créé au premier affichage : son dossier peut
    /// échouer à se créer, et l'écran caméra ne doit pas en dépendre.
    @State private var captureStore: CaptureStore?
    @State private var selected: FilmPreset = PresetLibrary.initial
    @State private var showSettings = false
    @State private var flash: FlashMode = .off
    @State private var isFrontCamera = false
    @State private var settings = CaptureSettings()
    @State private var lens: CameraLens = .wide
    @State private var isUltraWideAvailable = false
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var pressStart: Date?
    @State private var longPressTask: Task<Void, Never>?
    @State private var recordingFromPress = false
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
    private let settingsStore = CaptureSettingsStore()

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

    /// Ce que fait le déclencheur : une photo, ou une vidéo.
    /// `CaptureMode` vit dans AuraCore depuis que la règle « appui court /
    /// maintien » y est décidée : c'est la même valeur qui nourrit les tests.

    init() {
        let pipeline = CoreImagePipeline()
        let camera = CameraSource()
        self.pipeline = pipeline
        _camera = State(initialValue: camera)
        // Le délai de surveillance est large : une vraie caméra livre 30
        // images par seconde, trois secondes de silence ne sont pas un à-coup.
        _model = State(initialValue: PreviewModel(
            source: camera,
            pipeline: pipeline,
            stallTimeout: .seconds(3)
        ))
    }

    var body: some View {
        ZStack {
            AuraBackdrop()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 6)
                preview
                Spacer(minLength: 6)
                if showsLensSwitch {
                    lensSwitch
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                bottomBar
            }
            .animation(.snappy(duration: 0.2), value: showsLensSwitch)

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
                // `restart()` et pas `start()` : au retour, la session a pu
                // être suspendue par iOS. Repartir d'un arrêt complet puis
                // d'un démarrage, dans cet ordre garanti, évite l'image figée.
                model.restart()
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
        .onChange(of: settings) { _, newValue in
            // Le miroir et le cadrage sont lus à chaque frame : le changement
            // est immédiat, y compris pendant un enregistrement.
            applyMirror()
            settingsStore.save(newValue)
        }
        .sheet(isPresented: $showPicker) {
            PresetPicker(
                tab: $pickerTab,
                selectedID: selected.id,
                ambiances: PresetLibrary.ambiances,
                films: PresetLibrary.films,
                mood: PresetLibrary.moodCamera,
                mine: customEntries,
                onSelect: {
                    selected = $0
                    Haptics.select()
                },
                onCreate: {
                    showPicker = false
                    editorTarget = EditorTarget(seed: selected.preset, existing: false)
                },
                onEdit: { entry in
                    showPicker = false
                    if let custom = customPresets.first(where: { $0.id == entry.id }) {
                        editorTarget = EditorTarget(seed: custom, existing: true)
                    }
                }
            )
        }
        .sheet(item: $editorTarget) { target in
            AmbianceEditor(
                snapshot: model.rawFrame,
                seed: target.seed,
                existing: target.existing,
                onSave: { saveCustom($0) },
                onDelete: deleteAction(for: target)
            )
        }
        .sheet(isPresented: $showSettings) {
            SettingsPanel(
                timer: $settings.timer,
                ratio: $settings.ratio,
                mirrorFront: $settings.mirrorFront
            )
        }
        .sheet(isPresented: $showGallery) {
            if let captureStore {
                GalleryScreen(store: captureStore) { presetID in
                    applyPreset(id: presetID)
                }
            }
        }
    }

    // MARK: - Aperçu

    /// Rapport du cadre visible.
    ///
    /// Le cadrage choisi gagne sur le rapport natif du capteur : c'est lui qui
    /// décide de la forme de l'aperçu, donc de ce qui sera écrit. Sans frame
    /// (démarrage, simulateur), on retombe sur 4:3 portrait — la forme juste
    /// pour un iPhone tenu à la verticale.
    private var previewAspect: CGFloat {
        if let cropped = settings.ratio.cropAspect { return cropped }
        guard let frame = model.latestFrame, frame.height > 0 else { return 3.0 / 4.0 }
        return CGFloat(frame.width) / CGFloat(frame.height)
    }

    private var preview: some View {
        ZStack {
            MetalPreviewView(frame: model.latestFrame)

            CompositionOverlay(
                showsGrid: settings.showsGrid,
                showsLevel: settings.showsLevel,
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
                    .padding(.bottom, 112)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let countdown {
                countdownView(countdown)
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

    // MARK: - Réglages flottants

    private var showsLensSwitch: Bool {
        isUltraWideAvailable && !isFrontCamera
    }

    /// Le choix 0.5× / 1× : deux optiques réelles, pas un cran de zoom.
    private var lensSwitch: some View {
        HStack(spacing: 2) {
            ForEach([CameraLens.ultraWide, CameraLens.wide], id: \.self) { candidate in
                Button {
                    Task { await select(candidate) }
                    Haptics.select()
                } label: {
                    Text(candidate.title)
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background {
                            if lens == candidate {
                                Capsule().fill(.primary.opacity(0.18))
                            }
                        }
                }
                .buttonStyle(.plain)
                .disabled(isRecording)
                .accessibilityLabel(
                    candidate == .wide ? "Objectif 1×" : "Ultra grand-angle 0,5×"
                )
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }

    /// Le décompte du retardateur, au centre du cadre.
    private func countdownView(_ value: Int) -> some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.32))
            Circle()
                .strokeBorder(AuraTheme.gold, lineWidth: 2)
            Text("\(value)")
                .font(.system(size: 32, weight: .light, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 78, height: 78)
        .glassEffect(.regular, in: .circle)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
        .allowsHitTesting(false)
        .accessibilityLabel("Photo dans \(value) secondes")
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
        Haptics.rigid()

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
        HStack(spacing: 12) {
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
                .accessibilityLabel("Enregistrement en cours, \(elapsedLabel)")
            }

            // Toggles de prise de vue, à portée de pouce. Flash n'existe que
            // sur l'arrière ; grille et niveau sont indépendants.
            topToggle(
                flashSymbol,
                isActive: flash != .off,
                isEnabled: !isFrontCamera,
                label: "Flash : \(flashLabel)"
            ) {
                flash = flash.next
                camera.setFlash(flash)
                Haptics.select()
            }
            topToggle(
                "grid",
                isActive: settings.showsGrid,
                isEnabled: true,
                label: settings.showsGrid ? "Masquer la grille" : "Afficher la grille"
            ) {
                settings.showsGrid.toggle()
                Haptics.select()
            }
            topToggle(
                "level",
                isActive: settings.showsLevel,
                isEnabled: true,
                label: settings.showsLevel ? "Masquer le niveau" : "Afficher le niveau"
            ) {
                settings.showsLevel.toggle()
                Haptics.select()
            }

            if model.millisecondsPerFrame > 0 {
                // Instrument de mise au point, pas décoration : c'est la seule
                // mesure du coût réel du grain sur l'A15. À retirer quand les
                // presets seront calés.
                Text(String(format: "%.0f ms", model.millisecondsPerFrame))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .opacity(0.35)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    /// Un toggle rond du haut. Largeur fixe : il ne déplace jamais ses voisins
    /// quand son état change, contrairement à l'ancienne barre latérale qui
    /// faisait apparaître un libellé et décalait tout le reste.
    private func topToggle(
        _ systemImage: String,
        isActive: Bool,
        isEnabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(isActive ? AuraTheme.gold : Color.primary.opacity(isEnabled ? 0.85 : 0.25))
                .frame(width: 36, height: 36)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Déclencheur

    /// Le déclencheur : un appui court prend une photo (ou bascule la vidéo),
    /// un maintien ouvre un plan sans quitter le mode photo.
    ///
    /// Passe par un `DragGesture(minimumDistance: 0)` et non un `Button` : un
    /// bouton ne dit ni quand le doigt se pose ni combien de temps il reste, or
    /// c'est exactement ce qui sépare les deux gestes. La décision, elle, est
    /// dans `ShutterGesture` — donc testable sans écran.
    private var shutterButton: some View {
        ZStack {
            Circle()
                .strokeBorder(.primary.opacity(0.9), lineWidth: 2.5)
                .frame(width: 68, height: 68)

            if isRecording {
                // Le carré rouge est le signal universel du « ça tourne »,
                // quel que soit le mode depuis lequel le plan a été lancé.
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.red)
                    .frame(width: 28, height: 28)
            } else if mode == .video {
                RoundedRectangle(cornerRadius: 27, style: .continuous)
                    .fill(.red)
                    .frame(width: 54, height: 54)
            } else {
                Circle()
                    .fill(.primary.opacity(isCapturing ? 0.4 : 0.92))
                    .frame(width: 56, height: 56)
                    .scaleEffect(shutterPulse ? 0.84 : 1)
            }
        }
        .frame(width: 76, height: 76)
        .contentShape(.circle)
        .glassEffect(.regular.interactive(), in: .circle)
        .gesture(shutterGesture)
        .disabled(isCapturing)
        .animation(.snappy(duration: 0.22), value: isRecording)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityShutterLabel)
        .accessibilityAction { shutterTap() }
    }

    private var shutterGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in beginPress() }
            .onEnded { _ in endPress() }
    }

    /// Le doigt se pose : on arme le maintien.
    private func beginPress() {
        guard pressStart == nil else { return }
        pressStart = Date()
        Haptics.select()

        longPressTask?.cancel()
        longPressTask = Task {
            try? await Task.sleep(for: .seconds(ShutterGesture.longPressDuration))
            guard !Task.isCancelled, pressStart != nil else { return }
            guard ShutterGesture.shouldBeginRecording(
                mode: mode,
                isRecording: isRecording,
                heldFor: ShutterGesture.longPressDuration
            ) else { return }
            // Maintien confirmé : le plan démarre sans changer de mode, pour
            // que le relâchement rende la caméra à la photo.
            recordingFromPress = true
            beginRecording()
        }
    }

    /// Le doigt se lève : la durée décide, et la règle est dans AuraCore.
    private func endPress() {
        guard let start = pressStart else { return }
        pressStart = nil
        longPressTask?.cancel()
        longPressTask = nil
        let held = Date().timeIntervalSince(start)

        if recordingFromPress {
            recordingFromPress = false
            Task { await stopVideo() }
            return
        }

        switch ShutterGesture.action(
            mode: mode,
            isRecording: isRecording,
            recordingStartedByPress: false,
            heldFor: held
        ) {
        case .photo: triggerPhoto()
        case .startRecording: startVideo()
        case .stopRecording: Task { await stopVideo() }
        case .none: break
        }
    }

    /// Le chemin VoiceOver, qui n'a pas de durée de maintien.
    private func shutterTap() {
        switch mode {
        case .photo:
            triggerPhoto()
        case .video:
            if isRecording {
                Task { await stopVideo() }
            } else {
                startVideo()
            }
        }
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

    // MARK: - Barre de sélection (tout en bas)

    // MARK: - Barre du bas (permanente)

    /// Cinq boutons ronds en verre, toujours présents, comme dans la maquette :
    /// pellicules/ambiance, vidéo, déclencheur, bascule de caméra, réglages.
    ///
    /// Chaque bouton a une largeur fixe : rien ne se décale quand un état
    /// change, c'est le bug de l'ancienne barre latérale qui est écarté ici.
    private var bottomBar: some View {
        HStack(spacing: 0) {
            filmButton
            Spacer(minLength: 0)
            videoButton
            Spacer(minLength: 0)
            shutterButton
            Spacer(minLength: 0)
            flipButton
            Spacer(minLength: 0)
            settingsButton
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(
            Capsule()
                .fill(.primary.opacity(0.06))
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
        )
    }

    /// 1. Pellicules / ambiance : la couleur du preset, et l'entrée du sélecteur.
    private var filmButton: some View {
        dockButton(label: "Choisir une ambiance ou une pellicule, \(selected.name)") {
            openPicker()
        } content: {
            Circle()
                .fill(swatchGradient)
                .frame(width: 38, height: 38)
                .overlay {
                    Image(systemName: "film")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                }
        }
    }

    /// 2. Vidéo : bascule le mode. Actif quand on est en vidéo.
    private var videoButton: some View {
        dockButton(
            label: mode == .video ? "Passer en mode photo" : "Passer en mode vidéo",
            isActive: mode == .video
        ) {
            setMode(mode == .video ? .photo : .video)
        } content: {
            Image(systemName: mode == .video ? "video.fill" : "video")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(mode == .video ? AuraTheme.gold : Color.primary.opacity(0.85))
                .frame(width: 38, height: 38)
                .contentShape(.circle)
        }
    }

    /// 4. Bascule de caméra avant / arrière.
    private var flipButton: some View {
        dockButton(
            label: "Changer de caméra",
            isActive: isFrontCamera,
            isEnabled: !isRecording
        ) {
            Task { await switchCamera() }
        } content: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isFrontCamera ? AuraTheme.gold : Color.primary.opacity(0.85))
                .frame(width: 38, height: 38)
                .contentShape(.circle)
        }
    }

    /// 5. Paramètre : ouvre les réglages moins courants.
    private var settingsButton: some View {
        dockButton(label: "Réglages") {
            showSettings = true
        } content: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.primary.opacity(0.85))
                .frame(width: 38, height: 38)
                .contentShape(.circle)
        }
    }

    /// Un petit bouton rond de la barre du bas, en verre.
    private func dockButton(
        label: String,
        isActive: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> some View
    ) -> some View {
        Button(action: action) {
            content()
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.3)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// Bascule de mode photo / vidéo, avec retour haptique.
    private func setMode(_ next: CaptureMode) {
        guard next != mode, !isRecording else { return }
        withAnimation(.snappy(duration: 0.18)) { mode = next }
        Haptics.confirm()
    }

    /// Le dégradé du bouton de rendu, déduit du preset : froid quand la
    /// température est basse, chaud quand elle est haute, et saturé comme
    /// l'image le sera.
    private var swatchGradient: LinearGradient {
        let preset = selected.preset
        // 2500 K → bleu (0.58), 6500 K → neutre (0.09), 9000 K → orangé (0.03).
        let warm = min(max((preset.temperature - 2500) / 6500, 0), 1)
        let hue = 0.58 - warm * 0.55
        let saturation = min(max(preset.saturation * 0.45, 0.05), 0.85)
        let brightness = min(max(0.62 + preset.exposure * 0.12, 0.25), 0.95)
        return LinearGradient(
            colors: [
                Color(hue: hue, saturation: saturation * 0.55, brightness: brightness),
                Color(hue: hue, saturation: saturation, brightness: brightness * 0.55),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// L'ambiance maison sélectionnée, s'il y en a une.
    private var selectedCustom: AmbiancePreset? {
        customPresets.first { $0.id == selected.id }
    }

    private var customEntries: [FilmPreset] {
        customPresets.map(PresetLibrary.entry(for:))
    }

    private func openPicker() {
        // On ouvre sur l'onglet du preset courant : tomber sur Pellicules en
        // regardant une ambiance maison fait chercher ce qu'on a sous les yeux.
        pickerTab = LibraryTab.containing(
            presetID: selected.id,
            films: PresetLibrary.films,
            mood: PresetLibrary.moodCamera
        )
        showPicker = true
    }

    // MARK: - Photo

    /// Photo, avec le retardateur s'il est armé.
    ///
    /// Un second appui pendant le décompte l'annule : un retardateur qu'on ne
    /// peut pas rattraper est un piège, pas une aide.
    private func triggerPhoto() {
        guard countdown == nil else {
            cancelCountdown()
            return
        }
        guard settings.timer.isEnabled else {
            capture()
            return
        }
        startCountdown(settings.timer.seconds)
    }

    private func startCountdown(_ seconds: Int) {
        countdownTask?.cancel()
        withAnimation(.snappy(duration: 0.18)) { countdown = seconds }
        Haptics.select()

        countdownTask = Task {
            var remaining = seconds
            while remaining > 1 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                remaining -= 1
                withAnimation(.snappy(duration: 0.18)) { countdown = remaining }
                // Un tic par seconde : le décompte s'entend sans regarder.
                Haptics.select()
            }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { countdown = nil }
            capture()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        withAnimation(.easeOut(duration: 0.15)) { countdown = nil }
    }

    private func capture() {
        guard !isCapturing else { return }
        isCapturing = true
        pulseShutter()

        let aspect = previewAspect
        let pipeline = self.pipeline
        let camera = self.camera
        let preset = selected

        Task {
            defer { isCapturing = false }
            do {
                let photo = try await camera.capturePhoto()
                // Le rendu 12 MP et l'encodage JPEG bloqueraient le main
                // thread une fraction de seconde : on les sort de l'acteur.
                // La vignette de la relecture sort du même passage : elle est
                // le rendu exact de ce qui vient d'être écrit.
                let rendered = try await Task.detached(priority: .userInitiated) {
                    (
                        jpeg: try pipeline.captureJPEG(from: photo.pixelBuffer, croppedTo: aspect),
                        thumbnail: try? pipeline.thumbnailJPEG(from: photo.pixelBuffer, croppedTo: aspect),
                        size: pipeline.outputSize(for: photo.pixelBuffer, croppedTo: aspect)
                    )
                }.value

                try await PhotoLibrarySaver.save(jpeg: rendered.jpeg)
                await record(
                    kind: .photo,
                    preset: preset,
                    pixelSize: rendered.size,
                    thumbnail: rendered.thumbnail
                )
                Haptics.success()
                show(Banner(text: "Photo enregistrée", isError: false))
            } catch {
                show(Banner(text: message(for: error), isError: true))
            }
        }
    }

    /// Ajoute une prise au journal de relecture.
    ///
    /// L'échec est silencieux : la photo est déjà dans la pellicule, et une
    /// vignette manquante ne justifie pas d'afficher une erreur pour un
    /// enregistrement qui a réussi.
    private func record(
        kind: Capture.Kind,
        preset: FilmPreset,
        pixelSize: CGSize,
        thumbnail: Data?
    ) async {
        guard let captureStore else { return }
        let capture = Capture(
            kind: kind,
            presetName: preset.name,
            presetID: preset.id,
            pixelSize: pixelSize
        )
        await captureStore.add(capture, thumbnail: thumbnail)
    }

    private func pulseShutter() {
        Haptics.confirm()
        withAnimation(.easeOut(duration: 0.08)) { shutterPulse = true }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.easeIn(duration: 0.18)) { shutterPulse = false }
        }
    }

    // MARK: - Vidéo

    private func startVideo() {
        guard !isRecording else { return }
        recordingFromPress = false
        beginRecording()
    }

    private func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        Haptics.rigid()

        let pipeline = self.pipeline
        let camera = self.camera
        // Le cadrage est le même que celui de l'aperçu : le fichier vidéo est
        // donc encodé à la bonne forme, et non étiré à la lecture.
        let aspect = settings.ratio.cropAspect

        Task {
            do {
                // Le rendu passe par le même preset que l'aperçu et la photo :
                // une seule chaîne, donc un seul rendu à maintenir.
                _ = try await camera.startRecording(aspect: aspect) { source, destination in
                    pipeline.render(source, croppedTo: aspect, into: destination)
                    return true
                }
                recordingStart = Date()
                elapsed = 0
                startElapsedClock()
            } catch {
                isRecording = false
                recordingFromPress = false
                show(Banner(text: message(for: error), isError: true))
            }
        }
    }

    private func stopVideo() async {
        guard isRecording else { return }
        isRecording = false
        recordingFromPress = false
        elapsedTask?.cancel()
        elapsedTask = nil
        recordingStart = nil

        let camera = self.camera
        let pipeline = self.pipeline
        let preset = selected
        // La vignette d'une vidéo vient de la dernière frame de l'aperçu : le
        // fichier vidéo n'est pas décodable ici, et c'est bien l'image qu'on
        // avait sous les yeux qui doit s'afficher dans la relecture.
        let lastFrame = model.latestFrame
        let aspect = settings.ratio.cropAspect
        do {
            let url = try await camera.stopRecording()
            try await PhotoLibrarySaver.save(video: url)
            try? FileManager.default.removeItem(at: url)
            if let lastFrame {
                let rendered = await Task.detached(priority: .utility) {
                    (
                        thumbnail: try? pipeline.thumbnailJPEG(from: lastFrame.pixelBuffer, croppedTo: aspect),
                        size: pipeline.outputSize(for: lastFrame.pixelBuffer, croppedTo: aspect)
                    )
                }.value
                await record(
                    kind: .video,
                    preset: preset,
                    pixelSize: rendered.size,
                    thumbnail: rendered.thumbnail
                )
            }
            Haptics.success()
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
            // Une bascule ramène toujours sur le grand-angle : le 0.5× n'existe
            // qu'à l'arrière, et l'afficheur doit dire la vérité.
            lens = camera.currentLens
            applyMirror()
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

    /// Bascule d'optique arrière (0.5× ↔ 1×).
    private func select(_ next: CameraLens) async {
        guard next != lens else { return }
        do {
            try await camera.setLens(next)
            lens = camera.currentLens
            resetZoom()
        } catch {
            show(Banner(text: message(for: error), isError: true))
        }
    }

    /// Le miroir ne s'applique qu'à l'aperçu avant : retourner l'image de la
    /// caméra arrière inverserait le monde, ce qu'aucun photographe n'attend.
    private func applyMirror() {
        pipeline.mirrored = isFrontCamera && settings.mirrorFront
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
        if captureStore == nil {
            // Dossier indisponible (stockage plein, sandbox) : la relecture
            // reste vide, la caméra fonctionne quand même.
            captureStore = try? CaptureStore()
        }
        customPresets = customStore.load()

        let saved = store.load(
            fallback: .init(presetID: PresetLibrary.initial.id, compositionAids: true)
        )
        if let match = PresetLibrary.all.first(where: { $0.id == saved.presetID }) {
            selected = match
            pipeline.preset = match.preset
        } else if let custom = customPresets.first(where: { $0.id == saved.presetID }) {
            // Une ambiance maison survit au relancement comme les autres.
            selected = PresetLibrary.entry(for: custom)
            pipeline.preset = custom
        }
        settings = settingsStore.load()
        isUltraWideAvailable = camera.isUltraWideAvailable
        applyMirror()

        model.start()
        level.start()
    }

    private func persist() {
        // La grille et le niveau vivent dans `settings`, persistant déjà par
        // `CaptureSettingsStore`. Ici, seul le preset choisi reste à retenir.
        store.save(.init(presetID: selected.id, compositionAids: true))
    }

    // MARK: - Ambiances maison

    /// La suppression n'est offerte que sur une ambiance déjà enregistrée.
    private func deleteAction(for target: EditorTarget) -> (() -> Void)? {
        guard target.existing else { return nil }
        return { deleteCustom(id: target.seed.id) }
    }

    private func saveCustom(_ preset: AmbiancePreset) {
        customPresets = customStore.save(preset)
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
    }

    /// Réapplique le rendu d'une prise relue.
    ///
    /// L'ambiance a pu être supprimée depuis : dans ce cas on le dit, plutôt
    /// que de laisser la barre afficher un preset qui n'existe plus.
    private func applyPreset(id: String) {
        if let match = PresetLibrary.all.first(where: { $0.id == id }) {
            selected = match
        } else if let custom = customPresets.first(where: { $0.id == id }) {
            selected = PresetLibrary.entry(for: custom)
        } else {
            show(Banner(text: "Cette ambiance n'existe plus", isError: true))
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
