# Aura

Appareil photo iOS qui travaille l'**atmosphère** d'une image, pas son sujet.

SwiftUI natif, iOS 26.0+, cible iPhone 14. Aperçu filtré en direct, ambiance
choisie avant de déclencher, aucune retouche après coup : on cadre, on appuie,
on découvre.

---

## État

| | |
|---|---|
| Build + tests | verts (CI GitHub Actions, 98 tests / 10 suites) |
| IPA signée | non — IPA non signée produite en CI, signée à la main avec Sideloadly |
| Testée sur appareil | **non** — voir « Ce qui ne se vérifie qu'ici » |

## Ce que fait l'app

- **Aperçu en direct filtré.** Ce que l'écran montre est ce qui est écrit :
  même preset, même cadrage, même grain. Pas de rendu « après ».
- **Photos** JPEG 12 MP, recadrées sur le ratio exact de l'aperçu.
- **Vidéos** H.264 avec le même filtre, son du micro quand il est autorisé,
  plafonnées à 5 minutes.
- **Réglages en bas**, dans une barre de pastilles de verre : flash,
  retardateur (3 s / 10 s), cadrage (4:3, 1:1, 4:5, 16:9), miroir de l'aperçu
  avant, grille et niveau. Chaque appui avance d'un cran, la valeur se lit sous
  la pastille, et tout est retenu d'un lancement à l'autre.
- **Optiques** : bascule 0.5× / 1× sur l'arrière (deux capteurs réels, pas un
  cran de zoom).
- **Déclencheur à deux gestes** : appui court pour une photo, maintien pour
  ouvrir un plan vidéo sans quitter le mode photo.
- **Ambiances** : quatre réglages maison (Brume, Braise, Aube, Nuit), quatorze
  presets inspirés de pellicules réelles, et les ambiances qu'on crée soi-même.
- **Éditeur d'ambiance** : dix curseurs sur un arrêt sur image, sauvegarde
  locale (20 ambiances maximum).
- **Mise au point et exposition** au point touché, **zoom** numérique au
  pincement (1× → 6×, plafonné par le capteur), **niveau à bulle** et grille
  désactivables.
- Interface Liquid Glass, portrait, clair et sombre.

### Ambiances

`Brume` `Braise` `Aube` `Nuit`

### Pellicules

`Portra 400` `Gold 200` `Ektar 100` `Velvia 50` `Superia 400` `Pro 400H`
`Ektachrome E100` `800T` `Vision3 250D` `Tri-X 400` `HP5 Plus`
`Polaroid 600` `Lomo LC-A` `Vista 200`

Ce sont des **interprétations**, pas des émulations : chaque preset est réglé à
partir du caractère documenté de la pellicule (latitude, dominante, contraste,
grain), pas copié d'un LUT.

## Architecture

```
Sources/
  Aura/          app SwiftUI : écran caméra, éditeur, thème, overlay, saver
  AuraCore/      logique testable : capture, pipeline, presets, stockage
Tests/
  AuraCoreTests/ 98 tests, sans caméra
```

Deux targets, et une règle : **`AuraCore` ne connaît pas SwiftUI**, `Aura` ne
connaît pas AVFoundation.

- **`FrameSource`** — le seam qui rend tout ça testable. `CameraSource` livre
  des frames depuis `AVCaptureSession` ; `FileFrameSource` les livre depuis des
  fichiers. La CI n'a pas de caméra : sans ce seam, elle ne testerait rien du
  chemin réel.
- **`CoreImagePipeline`** — sept étages, exposition → balance des blancs →
  tonalité → saturation → vignettage → halation → grain. Grain et halation en
  Core Image pur (`CIRandomGenerator`, `CISoftLightBlendMode`, extraction des
  hautes lumières + flou + gains chauds), pas en kernel Metal : le kernel viendra
  quand on saura, mesures en main, quel étage coûte cher sur l'A15.
  Un seul `CIContext` pour l'aperçu, la photo et la vidéo.
- **`VideoRecording`** — `AVAssetWriter` et rien d'autre. L'appelant prête un
  buffer de destination, la classe encode. C'est ce qui permet de la tester avec
  des buffers synthétiques.
- **`PreviewModel`** — la boucle : frame → pipeline → affichage, avec la
  dernière frame brute gardée pour l'éditeur.
- **`CustomPresetStore`** — JSON dans `UserDefaults`, borné et tolérant au
  contenu corrompu.
- **`CaptureSettings`** — cadrage, retardateur et miroir, plus leur mémoire.
  Les décisions du déclencheur (`ShutterGesture`) vivent au même endroit, en
  fonctions pures : le seuil entre appui court et maintien se teste sans écran.
- **`SettingsDock`** — la barre de pastilles du bas, seule partie de l'UI qui
  touche à ces réglages.

### Décisions qui ont coûté cher

- `sessionPreset = .photo` — `.hd1920x1080` refuse `AVCapturePhotoOutput`.
- Aperçu plafonné à 1440 px de grand côté : le coût du grain devient constant
  au lieu de dépendre du format de session.
- Vidéo plafonnée à 1920 px de grand côté, dimensions paires.
- Une vidéo où aucune frame n'a été écrite est supprimée, pas rendue : sinon
  AVFoundation refuse d'ouvrir le fichier (`-11829`).
- Le zoom est refusé quand le maximum du capteur est inconnu. Une affectation
  hors bornes lève une exception Objective-C.

`docs/CONSTRAINTS.md` garde les faits mesurés (mémoire, capacités de l'iPhone 14,
ce que la CI ne peut pas voir).

## Compiler

Aucun Mac n'est nécessaire. `project.yml` est la source de vérité, le
`.xcodeproj` n'est **pas** versionné — il est régénéré en CI.

```bash
xcodegen generate
xcodebuild -project Aura.xcodeproj -scheme Aura -sdk iphoneos build
```

Sur un push vers `main`, GitHub Actions (`macos-26-intel`, gratuit sur repo
public) enchaîne : génération du projet, build Debug, tests sur simulateur,
build Release, IPA non signée en artifact `Aura-ipa`.

**Ne jamais lire le badge seul.** Le workflow utilise `set -o pipefail`, mais la
règle reste : télécharger l'artifact `logs` et vérifier `** BUILD SUCCEEDED **`
et `Test run with N tests … passed` dans le texte.

## Installer sur l'iPhone

1. Télécharger `Aura.ipa` depuis l'artifact du dernier run vert.
2. Sideloadly, iPhone branché, Apple ID gratuit (certificat de 7 jours).
3. Sur l'iPhone : Réglages → Général → VPN et gestion de l'appareil → faire
   confiance au profil développeur.
4. Réglages → Confidentialité et sécurité → **Mode développeur**, puis redémarrer.

## Ce qui ne se vérifie qu'ici

La CI et le simulateur n'ont pas de caméra. Restent à confirmer sur l'iPhone 14 :

- le rendu réel des presets, la force du grain et de la halation ;
- la fluidité de l'aperçu et le coût par frame sur l'A15 ;
- la synchronisation son/image des vidéos ;
- le sens de la mise au point au toucher (toucher en bas à gauche doit rendre
  net en bas à gauche) ;
- le ressenti du zoom au pincement ;
- la lisibilité de la barre de pastilles sur une image claire (verre sur ciel) ;
- le maintien du déclencheur : seuil de 0,4 s, et arrêt franc au relâchement ;
- la bascule 0.5× : champ réellement plus large, pas un recadrage ;
- le miroir avant : ce qu'on voit dans l'aperçu est bien ce qui est écrit ;
- l'icône sur l'écran d'accueil (le haut très sombre du logo peut se fondre
  dans le noir OLED).

## Suite

- TestFlight (99 $/an) quand l'app mérite d'être distribuée.
