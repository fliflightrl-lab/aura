import SwiftUI

/// Aides à la composition : grille des tiers et niveau à bulle.
///
/// Grille et niveau sont deux réglages distincts : un photographe peut vouloir
/// le niveau sans la grille, ou l'inverse. Quand les deux sont éteints, il ne
/// reste rien à l'écran.
struct CompositionOverlay: View {
    let showsGrid: Bool
    let showsLevel: Bool
    let roll: Double
    let isLevelValid: Bool

    /// En dessous de cet angle, l'horizon est considéré comme droit.
    private let levelTolerance = 1.5 * Double.pi / 180

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if showsGrid {
                    grid(in: geometry.size)
                }
                if showsLevel && isLevelValid {
                    levelLine(in: geometry.size)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    // MARK: - Grille

    private func grid(in size: CGSize) -> some View {
        Path { path in
            for step in 1...2 {
                let x = size.width * CGFloat(step) / 3
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))

                let y = size.height * CGFloat(step) / 3
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        .stroke(.white.opacity(0.28), lineWidth: 0.5)
    }

    // MARK: - Niveau

    private func levelLine(in size: CGSize) -> some View {
        let isLevel = abs(roll) < levelTolerance
        return Capsule()
            .fill(isLevel ? Color(hex: 0x7CE38B) : .white.opacity(0.75))
            .frame(width: size.width * 0.32, height: 1.5)
            .rotationEffect(.radians(roll))
            .position(x: size.width / 2, y: size.height / 2)
            .animation(.linear(duration: 0.08), value: isLevel)
    }
}
