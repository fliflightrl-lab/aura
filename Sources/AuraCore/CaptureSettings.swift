import CoreGraphics
import Foundation

/// Ce que fait le déclencheur : une photo, ou une vidéo.
///
/// Vit ici plutôt que dans la vue : la règle « appui court / maintien » se
/// décide à partir de ce mode, et une règle se teste sans caméra.
public enum CaptureMode: String, CaseIterable, Sendable {
    case photo
    case video

    public var title: String {
        switch self {
        case .photo: "PHOTO"
        case .video: "VIDÉO"
        }
    }
}

/// Rapport de forme du cadrage, exprimé en portrait (largeur / hauteur).
///
/// `full` est le rapport natif du capteur : il ne recadre rien. Les autres
/// appliquent le même rectangle à l'aperçu, à la photo et à la vidéo, ce qui
/// garde la promesse de l'app : on voit ce qui sera écrit.
public enum FrameRatio: String, CaseIterable, Identifiable, Sendable {
    case full = "4:3"
    case square = "1:1"
    case portrait = "4:5"
    case wide = "16:9"

    public var id: String { rawValue }

    public var title: String { rawValue }

    /// Largeur / hauteur, en orientation portrait.
    public var aspect: CGFloat {
        switch self {
        case .full: 3.0 / 4.0
        case .square: 1
        case .portrait: 4.0 / 5.0
        case .wide: 9.0 / 16.0
        }
    }

    /// Rapport à passer au recadrage.
    ///
    /// `nil` pour `full` : inutile de croiser le chemin de rendu pour ne rien
    /// rogner, et `FrameCrop` reste alors sur le rectangle entier.
    public var cropAspect: CGFloat? {
        self == .full ? nil : aspect
    }

    /// Cycle du bouton : 4:3 → 1:1 → 4:5 → 16:9 → 4:3.
    public var next: FrameRatio {
        switch self {
        case .full: .square
        case .square: .portrait
        case .portrait: .wide
        case .wide: .full
        }
    }
}

/// Retardateur.
///
/// Trois positions seulement : un retardateur à molette se règle moins vite
/// qu'il ne s'utilise.
public enum SelfTimer: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case three = 3
    case ten = 10

    public var id: Int { rawValue }

    public var seconds: Int { rawValue }

    public var isEnabled: Bool { self != .off }

    public var label: String {
        switch self {
        case .off: "OFF"
        case .three: "3 s"
        case .ten: "10 s"
        }
    }

    public var next: SelfTimer {
        switch self {
        case .off: .three
        case .three: .ten
        case .ten: .off
        }
    }
}

/// Les réglages de prise de vue, indépendants de l'interface.
public struct CaptureSettings: Equatable, Sendable {
    public var ratio: FrameRatio
    public var timer: SelfTimer
    /// Miroir de l'aperçu avant : ce que le sujet voit dans le miroir est ce
    /// qui est écrit, au lieu d'une image retournée à la découverte.
    public var mirrorFront: Bool
    /// Grille des tiers, affichée sur l'aperçu.
    public var showsGrid: Bool
    /// Niveau à bulle, affiché sur l'aperçu.
    public var showsLevel: Bool

    public init(
        ratio: FrameRatio = .full,
        timer: SelfTimer = .off,
        mirrorFront: Bool = false,
        showsGrid: Bool = true,
        showsLevel: Bool = true
    ) {
        self.ratio = ratio
        self.timer = timer
        self.mirrorFront = mirrorFront
        self.showsGrid = showsGrid
        self.showsLevel = showsLevel
    }

    public static let `default` = CaptureSettings()
}

/// Mémoire des réglages de prise de vue d'un lancement à l'autre.
///
/// Même philosophie que `PresetStore` : minuscule et incapable de bloquer le
/// démarrage. Une valeur inconnue (écrite par une version future, ou corrompue)
/// retombe sur le défaut.
public struct CaptureSettingsStore {
    private enum Key {
        static let ratio = "aura.settings.ratio"
        static let timer = "aura.settings.timer"
        static let mirror = "aura.settings.mirrorFront"
        static let grid = "aura.settings.grid"
        static let level = "aura.settings.level"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> CaptureSettings {
        let ratio = defaults.string(forKey: Key.ratio)
            .flatMap(FrameRatio.init(rawValue:)) ?? .full
        // `integer(forKey:)` rend 0 quand la clé est absente : `.off` est
        // exactement le bon défaut, inutile de distinguer les deux cas.
        let timer = SelfTimer(rawValue: defaults.integer(forKey: Key.timer)) ?? .off
        // `object(forKey:)` et pas `bool(forKey:)` : ce dernier confond
        // « jamais réglé » et « réglé à faux ».
        let mirror = defaults.object(forKey: Key.mirror) as? Bool ?? false
        let grid = defaults.object(forKey: Key.grid) as? Bool ?? true
        let level = defaults.object(forKey: Key.level) as? Bool ?? true
        return CaptureSettings(
            ratio: ratio, timer: timer, mirrorFront: mirror,
            showsGrid: grid, showsLevel: level
        )
    }

    public func save(_ settings: CaptureSettings) {
        defaults.set(settings.ratio.rawValue, forKey: Key.ratio)
        defaults.set(settings.timer.rawValue, forKey: Key.timer)
        defaults.set(settings.mirrorFront, forKey: Key.mirror)
        defaults.set(settings.showsGrid, forKey: Key.grid)
        defaults.set(settings.showsLevel, forKey: Key.level)
    }
}

/// Ce qu'un appui sur le déclencheur déclenche, décidé sans toucher à l'UI.
///
/// Deux gestes sur un seul bouton : l'appui court garde le geste évident, le
/// maintien ouvre un plan vidéo. La règle est ici, pure, pour être testée aux
/// bornes — un seuil mal placé se paie en photos prises pendant une vidéo.
public enum ShutterGesture {
    /// Durée à partir de laquelle un appui est un maintien, en secondes.
    public static let longPressDuration: TimeInterval = 0.4

    public enum Action: Equatable, Sendable {
        case photo
        case startRecording
        case stopRecording
        case none
    }

    /// Faut-il démarrer un plan pendant que le doigt tient le bouton ?
    ///
    /// Seulement en mode photo : en mode vidéo, l'appui est déjà un
    /// interrupteur, un maintien n'ajouterait rien.
    public static func shouldBeginRecording(
        mode: CaptureMode,
        isRecording: Bool,
        heldFor duration: TimeInterval
    ) -> Bool {
        guard mode == .photo, !isRecording else { return false }
        return isLongPress(duration)
    }

    /// Décide au relâchement du bouton.
    ///
    /// - `recordingStartedByPress` : le maintien a effectivement ouvert un plan.
    ///   Si oui, relâcher l'arrête — et ne prend surtout pas une photo au
    ///   passage.
    /// - Un maintien qui n'a pas pu démarrer (caméra occupée, refus) ne prend
    ///   pas de photo : l'intention était de filmer.
    public static func action(
        mode: CaptureMode,
        isRecording: Bool,
        recordingStartedByPress: Bool,
        heldFor duration: TimeInterval
    ) -> Action {
        switch mode {
        case .video:
            return isRecording ? .stopRecording : .startRecording
        case .photo:
            if recordingStartedByPress {
                return .stopRecording
            }
            return isLongPress(duration) ? .none : .photo
        }
    }

    public static func isLongPress(_ duration: TimeInterval) -> Bool {
        // Une durée non finie (horloge qui recule, valeur absurde) ne doit
        // jamais passer pour un appui court : on refuse de déclencher.
        guard duration.isFinite else { return true }
        return duration >= longPressDuration
    }
}
