import CoreGraphics
import Foundation

/// Une prise de vue conservée pour la relecture.
///
/// L'écran caméra écrit déjà la photo dans la pellicule ; il garde en plus une
/// copie légère (miniature + réglages) pour que la relecture montre **le rendu
/// exact** de chaque cliché. Une photo re-rendue depuis le preset courant
/// mentirait : elle afficherait les réglages d'aujourd'hui sur une image d'hier.
public struct Capture: Identifiable, Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case photo
        case video
    }

    public let id: String
    public let kind: Kind
    public let date: Date
    /// Nom du preset au moment du déclenchement, pour se souvenir du rendu.
    public let presetName: String
    /// Identifiant du preset : permet de le réappliquer d'un appui.
    public let presetID: String
    /// Taille en pixels du fichier écrit (pas celle de la miniature).
    public let pixelSize: CGSize

    public init(
        id: String = UUID().uuidString,
        kind: Kind,
        date: Date = Date(),
        presetName: String,
        presetID: String,
        pixelSize: CGSize
    ) {
        self.id = id
        self.kind = kind
        self.date = date
        self.presetName = presetName
        self.presetID = presetID
        self.pixelSize = pixelSize
    }

    /// Format court pour l'horodatage de la relecture.
    public func timeLabel(calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// « 1080 × 1440 » — la taille du fichier, pas de la vignette.
    public var sizeLabel: String {
        "\(Int(pixelSize.width)) × \(Int(pixelSize.height))"
    }
}

/// Ce que la relecture garde en mémoire, et pour combien de temps.
///
/// Bornée volontairement : une entrée pèse une miniature, pas la photo. Garder
/// tout l'historique d'un utilisateur dans `UserDefaults` serait un piège à
/// mémoire silencieux.
public enum CaptureLog {
    /// Nombre de prises gardées pour la relecture.
    public static let limit = 40

    /// Ajoute une prise en tête, en respectant la borne.
    public static func adding(_ capture: Capture, to existing: [Capture]) -> [Capture] {
        var result = existing
        result.insert(capture, at: 0)
        if result.count > limit {
            result.removeLast(result.count - limit)
        }
        return result
    }

    /// Retire une prise par identifiant.
    public static func removing(id: String, from existing: [Capture]) -> [Capture] {
        existing.filter { $0.id != id }
    }

    /// Trie de la plus récente à la plus ancienne.
    ///
    /// L'ordre de stockage ne suffit pas : une horloge qui recule (changement
    /// d'heure, appareil réglé à la main) mettrait une vieille photo en tête.
    public static func sorted(_ captures: [Capture]) -> [Capture] {
        captures.sorted { $0.date > $1.date }
    }

    /// Les prises d'un même jour, pour grouper la relecture par date.
    public static func groupedByDay(
        _ captures: [Capture],
        calendar: Calendar = .current
    ) -> [(day: Date, captures: [Capture])] {
        let sorted = sorted(captures)
        var groups: [(day: Date, captures: [Capture])] = []
        for capture in sorted {
            let day = calendar.startOfDay(for: capture.date)
            if let index = groups.firstIndex(where: { $0.day == day }) {
                groups[index].captures.append(capture)
            } else {
                groups.append((day, [capture]))
            }
        }
        return groups
    }

    /// Titre d'un groupe de jour : « Aujourd'hui », « Hier », sinon la date.
    public static func dayTitle(
        _ day: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Aujourd'hui" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday) {
            return "Hier"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: day)
    }
}
