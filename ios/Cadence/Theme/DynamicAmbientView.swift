import SwiftUI

/// Dynamic OLED + micro-dot texture + slowly breathing artwork-reactive mesh aura.
public struct DynamicAmbientView: View {
    public let primaryHex: String
    public let secondaryHex: String
    public var audioEnergy: Double = 0
    public var intensity: Double = 0.65

    public init(
        primaryHex: String = "#C8479E",
        secondaryHex: String = "#3D5FE8",
        audioEnergy: Double = 0,
        intensity: Double = 0.65
    ) {
        self.primaryHex = primaryHex
        self.secondaryHex = secondaryHex
        self.audioEnergy = audioEnergy
        self.intensity = intensity
    }

    public var body: some View {
        ZStack {
            CadenceTheme.oledBlack.ignoresSafeArea()

            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let pulse = 1.0 + audioEnergy * 0.22
                let primary = Color(hex: primaryHex)
                let secondary = Color(hex: secondaryHex)

                ZStack {
                    if #available(iOS 18.0, *) {
                        let dx = Float(sin(t * 0.35) * 0.14)
                        let dy = Float(cos(t * 0.28) * 0.14)
                        MeshGradient(
                            width: 3,
                            height: 3,
                            points: [
                                [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                                [0.0, 0.5], [0.5 + dx, 0.45 + dy], [1.0, 0.5],
                                [0.0, 1.0], [0.5 - dx, 1.0], [1.0, 1.0]
                            ],
                            colors: [
                                CadenceTheme.oledBlack, primary.opacity(0.24 * intensity), CadenceTheme.oledBlack,
                                secondary.opacity(0.18 * intensity), primary.opacity(0.42 * intensity * pulse), secondary.opacity(0.26 * intensity),
                                CadenceTheme.oledBlack, primary.opacity(0.20 * intensity), CadenceTheme.oledBlack
                            ]
                        )
                        .ignoresSafeArea()
                    } else {
                        ZStack {
                            RadialGradient(
                                colors: [primary.opacity(0.42 * intensity * pulse), .clear],
                                center: UnitPoint(x: 0.48 + sin(t * 0.35) * 0.12, y: 0.32 + cos(t * 0.27) * 0.08),
                                startRadius: 20,
                                endRadius: 360
                            )
                            RadialGradient(
                                colors: [secondary.opacity(0.30 * intensity * pulse), .clear],
                                center: UnitPoint(x: 0.65 - cos(t * 0.25) * 0.14, y: 0.66 + sin(t * 0.31) * 0.09),
                                startRadius: 10,
                                endRadius: 340
                            )
                        }
                        .ignoresSafeArea()
                    }
                }
            }

            // Ultra-subtle studio dot-grid texture matching Template 1 & Template 3
            Canvas { ctx, size in
                let step: CGFloat = 14
                let dot = CGRect(x: 0, y: 0, width: 1.2, height: 1.2)
                var y: CGFloat = 4
                while y < size.height {
                    var x: CGFloat = 4
                    while x < size.width {
                        ctx.fill(
                            Path(ellipseIn: dot.offsetBy(dx: x, dy: y)),
                            with: .color(Color.white.opacity(0.035))
                        )
                        x += step
                    }
                    y += step
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}
