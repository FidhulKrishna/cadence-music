import SwiftUI

public enum CadenceTheme {
    public static let oledBlack = Color(hex: "#040406")
    public static let obsidianCard = Color(hex: "#0C0D12")
    public static let smokedSurface = Color(hex: "#14151B")
    public static let plumGlow = Color(hex: "#C8479E")
    public static let sapphireGlow = Color(hex: "#3D5FE8")
    public static let emberGlow = Color(hex: "#FF6A2B")
    public static let copperEclipse = Color(hex: "#D46635")
    public static let hairlineBorder = Color.white.opacity(0.14)

    public static var specularGlassStroke: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.46),
                Color.white.opacity(0.08),
                Color.white.opacity(0.24)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public static var liquidDockStroke: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.75),
                Color.white.opacity(0.16),
                Color.white.opacity(0.12),
                Color.white.opacity(0.55)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (200, 71, 158)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}
