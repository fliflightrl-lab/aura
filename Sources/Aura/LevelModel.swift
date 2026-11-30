import CoreMotion
import Foundation
import Observation

/// Niveau à bulle : l'angle d'inclinaison du téléphone dans le plan de l'écran,
/// calculé depuis le vecteur de gravité.
///
/// Pourquoi la gravité et pas `attitude.roll` : `roll` devient instable quand
/// le téléphone pointe vers le sol ou le plafond, exactement les poses où l'on
/// cadre un horizon. La gravité donne un angle franc tant que l'appareil reste
/// à peu près vertical, et on sait dire quand la mesure n'a plus de sens.
@MainActor
@Observable
final class LevelModel {
    /// Inclinaison dans le plan de l'écran, en radians. 0 = niveau.
    /// Positive quand le téléphone tourne dans le sens antihoraire.
    private(set) var roll: Double = 0
    /// Faux quand le téléphone est trop incliné vers le sol pour que l'angle
    /// veuille dire quoi que ce soit.
    private(set) var isMeasurementValid = false
    /// Faux sur simulateur, où il n'y a pas de centrale inertielle.
    private(set) var isAvailable = false

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    func start() {
        guard pollTask == nil, manager.isDeviceMotionAvailable else { return }
        isAvailable = true
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical)

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.update()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        manager.stopDeviceMotionUpdates()
        roll = 0
        isMeasurementValid = false
    }

    private func update() {
        guard let gravity = manager.deviceMotion?.gravity else {
            isMeasurementValid = false
            return
        }
        // Au-delà de ~49° d'inclinaison vers le sol, la projection sur le plan
        // de l'écran s'écrase et l'angle n'a plus de sens.
        isMeasurementValid = abs(gravity.z) < 0.65
        guard isMeasurementValid else { return }
        roll = atan2(-gravity.x, -gravity.y)
    }
}
