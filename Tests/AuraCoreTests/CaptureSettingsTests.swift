import CoreGraphics
import Foundation
import Testing
@testable import AuraCore

/// Les réglages de prise de vue : les valeurs qu'ils annoncent, le cycle des
/// boutons, et la mémoire d'un lancement à l'autre.
@Suite("Réglages de prise de vue")
struct CaptureSettingsTests {
    private func makeStore() -> (store: CaptureSettingsStore, defaults: UserDefaults, suite: String) {
        let suite = "aura.tests.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (CaptureSettingsStore(defaults: defaults), defaults, suite)
    }

    @Test("Le défaut ne recadre rien et n'ajoute aucun retard")
    func defaults() {
        let settings = CaptureSettings.default
        #expect(settings.ratio == .full)
        #expect(settings.timer == .off)
        #expect(settings.mirrorFront == false)
        // `full` est le rapport natif : passer par le recadrage serait du
        // travail GPU pour ne rien rogner.
        #expect(settings.ratio.cropAspect == nil)
    }

    @Test("Les rapports sont exprimés en portrait")
    func aspects() {
        // Comparaison à tolérance : un rapport est un flottant, l'égalité bit
        // à bit n'est pas ce qu'on veut vérifier — la valeur, si.
        let expected: [(FrameRatio, Double)] = [
            (.full, 3.0 / 4.0),
            (.square, 1.0),
            (.portrait, 4.0 / 5.0),
            (.wide, 9.0 / 16.0),
        ]
        for (ratio, value) in expected {
            #expect(abs(Double(ratio.aspect) - value) < 1e-9)
        }
    }

    @Test("Le bouton de cadrage fait le tour complet sans se bloquer")
    func ratioCycle() {
        var ratio = FrameRatio.full
        var seen: [FrameRatio] = []
        for _ in 0..<4 {
            ratio = ratio.next
            seen.append(ratio)
        }
        #expect(seen == [.square, .portrait, .wide, .full])
    }

    @Test("Le retardateur fait le tour complet")
    func timerCycle() {
        var timer = SelfTimer.off
        var seen: [SelfTimer] = []
        for _ in 0..<3 {
            timer = timer.next
            seen.append(timer)
        }
        #expect(seen == [.three, .ten, .off])
    }

    @Test("Les libellés du retardateur sont ceux qu'on lit sous la pastille")
    func timerLabels() {
        #expect(SelfTimer.off.label == "OFF")
        #expect(SelfTimer.three.label == "3 s")
        #expect(SelfTimer.ten.label == "10 s")
        #expect(SelfTimer.off.isEnabled == false)
        #expect(SelfTimer.three.seconds == 3)
    }

    @Test("Aller-retour complet des réglages")
    func roundTrip() {
        let (store, defaults, suite) = makeStore()
        store.save(CaptureSettings(ratio: .wide, timer: .ten, mirrorFront: true))
        #expect(store.load() == CaptureSettings(ratio: .wide, timer: .ten, mirrorFront: true))
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Un magasin neuf rend les défauts")
    func empty() {
        let (store, defaults, suite) = makeStore()
        #expect(store.load() == .default)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Une valeur inconnue retombe sur le défaut au lieu de bloquer")
    func unknownValues() {
        let (store, defaults, suite) = makeStore()
        defaults.set("21:9", forKey: "aura.settings.ratio")
        defaults.set(42, forKey: "aura.settings.timer")
        let loaded = store.load()
        #expect(loaded.ratio == .full)
        #expect(loaded.timer == .off)
        defaults.removePersistentDomain(forName: suite)
    }
}

/// La règle « appui court / maintien » du déclencheur.
///
/// C'est la seule partie du geste qui peut être fausse sans que rien ne
/// plante : une photo prise pendant une vidéo, ou un plan qui ne s'arrête pas.
@Suite("Déclencheur")
struct ShutterGestureTests {
    @Test("Un appui court en photo prend une photo")
    func tapPhoto() {
        #expect(
            ShutterGesture.action(
                mode: .photo, isRecording: false,
                recordingStartedByPress: false, heldFor: 0.05
            ) == .photo
        )
    }

    @Test("Le seuil est inclusif : 0,4 s est déjà un maintien")
    func threshold() {
        #expect(ShutterGesture.isLongPress(ShutterGesture.longPressDuration - 0.001) == false)
        #expect(ShutterGesture.isLongPress(ShutterGesture.longPressDuration))
        #expect(ShutterGesture.isLongPress(3))
    }

    @Test("Le maintien n'ouvre un plan qu'en photo, et pas pendant un plan")
    func beginRecording() {
        #expect(
            ShutterGesture.shouldBeginRecording(
                mode: .photo, isRecording: false, heldFor: 0.5
            )
        )
        #expect(
            ShutterGesture.shouldBeginRecording(
                mode: .photo, isRecording: false, heldFor: 0.1
            ) == false
        )
        // En vidéo, l'appui est déjà un interrupteur.
        #expect(
            ShutterGesture.shouldBeginRecording(
                mode: .video, isRecording: false, heldFor: 2
            ) == false
        )
        #expect(
            ShutterGesture.shouldBeginRecording(
                mode: .photo, isRecording: true, heldFor: 2
            ) == false
        )
    }

    @Test("Relâcher un maintien arrête le plan, sans prendre de photo")
    func releaseFromPress() {
        #expect(
            ShutterGesture.action(
                mode: .photo, isRecording: true,
                recordingStartedByPress: true, heldFor: 1.2
            ) == .stopRecording
        )
    }

    @Test("Un maintien qui n'a pas pu démarrer ne déclenche rien")
    func failedLongPress() {
        #expect(
            ShutterGesture.action(
                mode: .photo, isRecording: false,
                recordingStartedByPress: false, heldFor: 1.0
            ) == .none
        )
    }

    @Test("En mode vidéo, l'appui bascule l'enregistrement")
    func videoToggle() {
        #expect(
            ShutterGesture.action(
                mode: .video, isRecording: false,
                recordingStartedByPress: false, heldFor: 0.05
            ) == .startRecording
        )
        #expect(
            ShutterGesture.action(
                mode: .video, isRecording: true,
                recordingStartedByPress: false, heldFor: 0.05
            ) == .stopRecording
        )
    }

    @Test("Une durée absurde ne passe jamais pour un appui court")
    func absurdDuration() {
        #expect(ShutterGesture.isLongPress(.nan))
        #expect(ShutterGesture.isLongPress(.infinity))
    }
}

/// Le cadrage vidéo : la taille d'encodage doit suivre le rapport choisi,
/// sinon le fichier sort étiré.
@Suite("Cadrage vidéo")
struct CaptureSizeTests {
    @Test("Un rapport identique ne change pas la taille")
    func unchanged() {
        let size = CGSize(width: 1080, height: 1440)
        #expect(FrameCrop.size(size, croppedTo: nil) == size)
        #expect(FrameCrop.size(size, croppedTo: 3.0 / 4.0) == size)
    }

    @Test("Un carré rogne la hauteur")
    func square() {
        let size = FrameCrop.size(CGSize(width: 1080, height: 1440), croppedTo: 1)
        #expect(size == CGSize(width: 1080, height: 1080))
    }

    @Test("Un 16:9 rogne la largeur")
    func wide() {
        let size = FrameCrop.size(CGSize(width: 1080, height: 1440), croppedTo: 9.0 / 16.0)
        #expect(size == CGSize(width: 810, height: 1440))
    }

    @Test("Un rapport absurde laisse la taille intacte")
    func degenerate() {
        let size = CGSize(width: 1080, height: 1440)
        #expect(FrameCrop.size(size, croppedTo: 0) == size)
        #expect(FrameCrop.size(size, croppedTo: -2) == size)
        #expect(FrameCrop.size(size, croppedTo: .nan) == size)
        #expect(FrameCrop.size(size, croppedTo: .infinity) == size)
    }

    @Test("La taille d'encodage reste paire, quel que soit le cadrage")
    func evenDimensions() {
        for ratio in FrameRatio.allCases {
            let size = CameraSource.videoSize(
                for: FrameCrop.size(CGSize(width: 1080, height: 1440), croppedTo: ratio.cropAspect)
            )
            #expect(Int(size.width) % 2 == 0)
            #expect(Int(size.height) % 2 == 0)
        }
        // 810 est pair, mais un rapport impair ne doit pas sortir tel quel.
        let odd = CameraSource.videoSize(for: CGSize(width: 811, height: 1001))
        #expect(Int(odd.width) % 2 == 0)
        #expect(Int(odd.height) % 2 == 0)
    }
}
