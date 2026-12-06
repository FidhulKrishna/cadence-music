import SwiftUI

public struct LosslessBadge: View {
    public let track: Track
    public var compact: Bool = false

    public init(track: Track, compact: Bool = false) {
        self.track = track
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: 5) {
            Image(systemName: track.isTrueLossless ? "waveform.badge.magnifyingglass" : "waveform")
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                .foregroundStyle(track.isHiRes ? CadenceTheme.emberGlow : (track.isLossless ? Color(hex: "#8FE3FF") : .white.opacity(0.65)))
            Text(compact ? track.shortQualityBadge : track.qualityBadge)
                .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, compact ? 8 : 11)
        .padding(.vertical, compact ? 4 : 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(
                    track.isHiRes
                        ? CadenceTheme.emberGlow.opacity(0.45)
                        : Color.white.opacity(0.16),
                    lineWidth: 0.75
                )
        )
    }
}
