import SwiftUI

/// Circular smoked Liquid Glass icon button matching Template 1 & Now Playing top controls.
public struct LiquidGlassCircleButton: View {
    public let systemName: String
    public var size: CGFloat = 44
    public var tint: Color = .white
    public let action: () -> Void

    public init(
        systemName: String,
        size: CGFloat = 44,
        tint: Color = .white,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.size = size
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button {
            HapticEngine.shared.cardTap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.white.opacity(0.04), in: Circle())
                .overlay(
                    Circle()
                        .stroke(CadenceTheme.specularGlassStroke, lineWidth: 0.9)
                )
        }
        .buttonStyle(LiquidPressStyle())
    }
}

/// Squircle card with smoked glass surface and intense bottom-edge luminous under-glow (Template 3).
public struct LuminousEdgeCard<Content: View>: View {
    public var cornerRadius: CGFloat = 34
    public var glowColor: Color = CadenceTheme.emberGlow
    public var glowIntensity: Double = 0.85
    @ViewBuilder public let content: () -> Content

    public init(
        cornerRadius: CGFloat = 34,
        glowColor: Color = CadenceTheme.emberGlow,
        glowIntensity: Double = 0.85,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.glowColor = glowColor
        self.glowIntensity = glowIntensity
        self.content = content
    }

    public var body: some View {
        content()
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(0.65)

                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(hex: "#14151C").opacity(0.86),
                                    Color(hex: "#090A0E").opacity(0.92),
                                    glowColor.opacity(0.32 * glowIntensity)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Bottom luminous lip glow
                    VStack {
                        Spacer()
                        RadialGradient(
                            colors: [
                                glowColor.opacity(0.85 * glowIntensity),
                                glowColor.opacity(0.28 * glowIntensity),
                                .clear
                            ],
                            center: .bottom,
                            startRadius: 6,
                            endRadius: 170
                        )
                        .frame(height: 110)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.26),
                                Color.white.opacity(0.07),
                                glowColor.opacity(0.95 * glowIntensity)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.3
                    )
            )
            .shadow(color: glowColor.opacity(0.22 * glowIntensity), radius: 22, y: 8)
    }
}

/// Smoked Liquid Glass bento surface matching Template 5.
public struct SmokedGlassCard<Content: View>: View {
    public var cornerRadius: CGFloat = 24
    public var tintColor: Color = .clear
    @ViewBuilder public let content: () -> Content

    public init(
        cornerRadius: CGFloat = 24,
        tintColor: Color = .clear,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.tintColor = tintColor
        self.content = content
    }

    public var body: some View {
        content()
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(0.55)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.06),
                                    Color.black.opacity(0.45)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    if tintColor != .clear {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tintColor.opacity(0.18))
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(CadenceTheme.specularGlassStroke, lineWidth: 0.85)
            )
    }
}

/// Template 4 nocturnal copper/amber eclipse horizon visual for Resolver & Empty States.
public struct EclipseHorizonBackdrop: View {
    public var accent: Color = CadenceTheme.copperEclipse

    public init(accent: Color = CadenceTheme.copperEclipse) {
        self.accent = accent
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: "#050406")

                // Soft atmospheric upward glow
                RadialGradient(
                    colors: [accent.opacity(0.65), accent.opacity(0.14), .clear],
                    center: UnitPoint(x: 0.5, y: 0.88),
                    startRadius: 10,
                    endRadius: geo.size.width * 0.72
                )

                // Dark curved foreground planet/horizon edge
                Circle()
                    .fill(Color(hex: "#040406"))
                    .frame(width: geo.size.width * 1.65, height: geo.size.width * 1.65)
                    .overlay(
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.65), accent.opacity(0.9), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.8
                            )
                    )
                    .offset(y: geo.size.height * 0.78)
            }
            .clipped()
        }
    }
}

/// Template 1 concentric dotted wave arcs with glowing white focal nodes.
public struct ConcentricWaveRings: View {
    public var isAnimating: Bool = true
    public var energy: Double = 0.3

    public init(isAnimating: Bool = true, energy: Double = 0.3) {
        self.isAnimating = isAnimating
        self.energy = energy
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = isAnimating ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { ctx, size in
                let centerOffsets: [CGFloat] = [-0.28, 0.0, 0.28]
                let baseY = size.height * 0.86
                let radius = min(size.width * 0.38, size.height * 0.92)

                for (idx, relX) in centerOffsets.enumerated() {
                    let cx = size.width * (0.5 + relX)
                    let breathe = 1.0 + sin(t * 1.6 + Double(idx)) * (0.04 + energy * 0.08)
                    let rect = CGRect(
                        x: cx - radius * breathe,
                        y: baseY - radius * breathe,
                        width: radius * 2 * breathe,
                        height: radius * 2 * breathe
                    )
                    let path = Path(ellipseIn: rect)
                    ctx.stroke(
                        path,
                        with: .color(Color.white.opacity(0.22)),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 5])
                    )

                    let nodeAngle = -Double.pi * 0.55 + Double(idx) * 0.45 + sin(t * 0.9 + Double(idx)) * 0.2
                    let nx = cx + cos(nodeAngle) * radius * breathe
                    let ny = baseY + sin(nodeAngle) * radius * breathe
                    let dotRect = CGRect(x: nx - 2.5, y: ny - 2.5, width: 5, height: 5)
                    ctx.fill(Path(ellipseIn: dotRect), with: .color(.white.opacity(0.9)))
                }
            }
        }
    }
}

/// Template 2 floating iOS 26 Liquid Glass capsule navigation dock.
public struct LiquidGlassTabBar: View {
    @Binding public var selectedTab: CadenceTab
    public var inboxBadgeCount: Int = 0
    @Namespace private var glassLensNamespace

    public init(selectedTab: Binding<CadenceTab>, inboxBadgeCount: Int = 0) {
        self._selectedTab = selectedTab
        self.inboxBadgeCount = inboxBadgeCount
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(CadenceTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    if selectedTab != tab {
                        HapticEngine.shared.tabSwitch()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                            selectedTab = tab
                        }
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(Color.white.opacity(0.18))
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(Color.white.opacity(0.32), lineWidth: 0.8)
                                )
                                .matchedGeometryEffect(id: "liquidLens", in: glassLensNamespace)
                        }

                        VStack(spacing: 3) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: tab.iconName)
                                    .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                                    .symbolEffect(.bounce, value: isSelected)
                                if tab == .inbox && inboxBadgeCount > 0 {
                                    Circle()
                                        .fill(CadenceTheme.emberGlow)
                                        .frame(width: 7, height: 7)
                                        .offset(x: 6, y: -2)
                                }
                            }
                            Text(tab.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                        }
                        .foregroundStyle(isSelected ? .white : Color.white.opacity(0.68))
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                    }
                    .frame(height: 54)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            ZStack {
                Capsule()
                    .fill(.ultraThinMaterial)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.14),
                                Color.black.opacity(0.28)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        )
        .overlay(
            Capsule()
                .stroke(CadenceTheme.liquidDockStroke, lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 24, y: 12)
        .padding(.horizontal, 20)
    }
}

public struct LiquidPressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
