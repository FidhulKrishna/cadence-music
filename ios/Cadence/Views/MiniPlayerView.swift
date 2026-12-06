import SwiftUI

/// Floating frosted capsule mini-player sitting gracefully above the Liquid Glass Tab Bar.
public struct MiniPlayerView: View {
    @EnvironmentObject private var player: AudioPlayerService
    @EnvironmentObject private var appState: AppState

    public init() {}

    public var body: some View {
        if let track = player.currentTrack {
            let accent = Color(hex: track.primaryHex)
            let total = max(player.duration, track.durationSeconds, 1)
            let progress = min(max(player.currentTime / total, 0), 1)

            Button {
                HapticEngine.shared.cardTap()
                appState.isNowPlayingExpanded = true
            } label: {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        ArtworkView(track: track, cornerRadius: 11, showShadow: false)
                            .frame(width: 42, height: 42)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(track.artist)
                                    .font(.system(size: 12, weight: .regular, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(1)
                                Text("·")
                                    .foregroundStyle(.white.opacity(0.4))
                                Text(track.shortQualityBadge)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(accent)
                            }
                        }

                        Spacer(minLength: 6)

                        if player.isPlaying {
                            AudioVisualizerView(
                                levels: player.spectrumLevels,
                                isPlaying: player.isPlaying,
                                barCount: 4,
                                accentColor: .white,
                                secondaryColor: accent,
                                height: 15
                            )
                            .padding(.trailing, 4)
                        }

                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 30, height: 34)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    // Thin glowing progress hairline along bottom edge of mini-player
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Color.white.opacity(0.08)
                            LinearGradient(
                                colors: [.white.opacity(0.9), accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 2)
                }
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(accent.opacity(0.10))
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(CadenceTheme.specularGlassStroke, lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
            }
            .buttonStyle(LiquidPressStyle())
            .padding(.horizontal, 20)
        }
    }
}
