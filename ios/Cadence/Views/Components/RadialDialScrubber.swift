import SwiftUI

/// Precision radial tick dial & scrubber needle inspired by Template 3 & ui_now_playing mockup.
public struct RadialDialScrubber: View {
    public let progress: Double
    public let accentColor: Color
    public var tickCount: Int = 64
    public var onScrub: ((Double) -> Void)? = nil

    @State private var isDragging: Bool = false

    public init(
        progress: Double,
        accentColor: Color = CadenceTheme.emberGlow,
        tickCount: Int = 64,
        onScrub: ((Double) -> Void)? = nil
    ) {
        self.progress = min(max(progress, 0), 1)
        self.accentColor = accentColor
        self.tickCount = tickCount
        self.onScrub = onScrub
    }

    public var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let outerR = size * 0.47
            let startDeg: Double = 145
            let spanDeg: Double = 250

            ZStack {
                Canvas { ctx, _ in
                    for i in 0..<tickCount {
                        let frac = Double(i) / Double(max(tickCount - 1, 1))
                        let angle = (startDeg + frac * spanDeg) * .pi / 180.0
                        let isMajor = i % 8 == 0
                        let isLit = frac <= progress

                        let innerR = outerR - (isMajor ? 10.5 : 6.5)
                        let p1 = CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR)
                        let p2 = CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR)

                        var path = Path()
                        path.move(to: p1)
                        path.addLine(to: p2)

                        let strokeColor: Color = isLit
                            ? accentColor.opacity(isMajor ? 0.95 : 0.72)
                            : Color.white.opacity(isMajor ? 0.28 : 0.14)
                        ctx.stroke(path, with: .color(strokeColor), lineWidth: isMajor ? 1.4 : 0.9)
                    }

                    // Active progress arc highlight
                    var arcPath = Path()
                    arcPath.addArc(
                        center: center,
                        radius: outerR + 4,
                        startAngle: .degrees(startDeg),
                        endAngle: .degrees(startDeg + progress * spanDeg),
                        clockwise: false
                    )
                    ctx.stroke(
                        arcPath,
                        with: .color(accentColor.opacity(0.85)),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                    )

                    // Slender glowing needle
                    let needleAngle = (startDeg + progress * spanDeg) * .pi / 180.0
                    let n1 = CGPoint(x: center.x + cos(needleAngle) * (outerR - 17), y: center.y + sin(needleAngle) * (outerR - 17))
                    let n2 = CGPoint(x: center.x + cos(needleAngle) * (outerR + 6), y: center.y + sin(needleAngle) * (outerR + 6))
                    var needle = Path()
                    needle.move(to: n1)
                    needle.addLine(to: n2)
                    ctx.stroke(
                        needle,
                        with: .color(.white),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                }
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard let onScrub else { return }
                        isDragging = true
                        let dx = value.location.x - center.x
                        let dy = value.location.y - center.y
                        var deg = atan2(dy, dx) * 180.0 / .pi
                        if deg < 0 { deg += 360 }
                        // Map [145..395] -> [0..1]
                        var shifted = deg - startDeg
                        if shifted < -60 { shifted += 360 }
                        let clamped = min(max(shifted / spanDeg, 0), 1)
                        HapticEngine.shared.scrubTick()
                        onScrub(clamped)
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .scaleEffect(isDragging ? 1.015 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isDragging)
        }
    }
}
