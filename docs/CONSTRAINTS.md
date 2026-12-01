# Contraintes vérifiées

Faits mesurés ou documentés, pas des préférences. À ne pas contredire sans
preuve contraire. Sert d'entrée à la session d'architecture.

## Appareil de test

**iPhone 14 (non-Pro)** — A15 Bionic, 6 Go de RAM, iOS 27.

| Capacité | Statut | Source |
|---|---|---|
| ProRAW | ❌ Pro models uniquement | Apple — About Apple ProRAW |
| Capteur 48 MP | ❌ 12 MP | fiche technique |
| LiDAR | ❌ Pro uniquement | fiche technique |
| Téléobjectif | ❌ grand-angle + ultra grand-angle | fiche technique |
| Apple Intelligence | ❌ A17 Pro minimum | Apple / MacRumors |
| Liquid Glass | ✅ iOS 26+ | WWDC25 |
| Metal 3 | ✅ | A15 |

**Conséquences fermes :**

- Pipeline unique **JPEG/HEIF** custom. Pas de chemin ProRAW à maintenir.
- Plafond naturel **12 MP**. Aucune fonctionnalité 24/48 MP.
- Aucun LLM on-device. Toute fonction « intelligente » = CoreML maison ou API.
- Émulation de lentilles **purement numérique** (2 optiques physiques).

## Cible de déploiement

**iOS 26.0 minimum.** Liquid Glass natif, zéro code de repli. Couvre iPhone 11
et suivants. Le fallback pré-26 doublerait l'UI à écrire et à tester pour un
différenciateur qui est justement le verre.

**iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`). L'app est en portrait et
pensée pour un capteur de téléphone ; garder l'iPad dans la cible imposerait de
supporter toutes les orientations et le multitâche pour un écran qu'on ne vise
pas. Corollaire : plus d'avertissement d'orientation au build.

## Budget mémoire (mesuré)

Un buffer 12 MP (4032 × 3024) :

| Format | 1 buffer | 4 passes |
|---|---|---|
| RGBA8 | 46,5 Mo | 186 Mo |
| RGBA16F | 93 Mo | 372 Mo |

Budget applicatif visé : **2 Go** sur 6 Go. RGBA8 tient largement.
RGBA16F passe mais interdit les chaînes longues.

Aperçu live : rendre depuis un flux 1080p (7,9 Mo), jamais en pleine
résolution. Le 12 MP ne s'applique qu'à la capture finale.

## Ce que la CI ne peut pas tester

GitHub Actions n'a **pas de caméra**. Le simulateur iOS non plus — Apple le
documente dans son sample AVCam :

> « Because Simulator doesn't have access to device cameras, it isn't suitable
> for running the app—you'll need to run it on a device. »

Donc :

- La CI teste la **logique** : courbes de tone, calculs de presets, conversion
  de couleurs, mapping d'exposition.
- La CI teste le rendu sur des **fixtures image** via `VNImageRequestHandler`
  (accepte un `URL`) ou `VNVideoProcessor` (analyse offline, synchrone).
- La capture live, la latence réelle, le 60 fps et la thermique ne se testent
  **que sur l'iPhone 14, physiquement**.

## Outillage de build

Xcode et le toolchain Apple sont indisponibles sur cette machine Windows.

| Étape | Outil | Coût |
|---|---|---|
| Compilation | GitHub Actions `macos-26` (repo public) | 0 € |
| Génération du projet | XcodeGen depuis `project.yml` | 0 € |
| Installation sur l'iPhone | Sideloadly (USB, Apple ID gratuit) | 0 € |
| Distribution | TestFlight | 99 $/an |

GitHub documente : « Use of the standard GitHub-hosted runners is free and
unlimited on public repositories. »

**Le `.xcodeproj` n'est pas versionné.** `project.yml` est la source de vérité,
`xcodegen generate` le reconstruit. Corollaire : ne jamais éditer le
`.pbxproj` à la main.

## Seam d'injection des frames

Puisque ni la CI ni le simulateur n'ont de caméra, `FrameSource` doit accepter
une implémentation fichier dès le premier jour. Rétrofitter ce seam plus tard
signifie réécrire timestamps, orientation, backpressure et fin de flux.

## Écarté

- **SwiftData** : possible en CI (vrai toolchain), mais à trancher face à Core
  Data sur un projet gourmand en images.
- **xtool** : fonctionne, mais exige Swift 6.4 + usbmuxd + USBIPD + un
  Xcode.xip de 10+ Go. 2-3 h de mise en place et friction USB permanente.
  Le chemin GitHub Actions + Sideloadly est plus court pour le même résultat.