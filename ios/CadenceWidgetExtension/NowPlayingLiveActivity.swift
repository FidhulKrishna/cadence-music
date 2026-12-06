import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

struct NowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CadencePlaybackAttributes.self) { context in
            lockScreenView(context.state)
                .activityBackgroundTint(Color.black.opacity(0.84))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let accent = colorFromHex(context.state.primaryHex)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    artworkThumbnail(context.state.artworkFileName, accent: accent)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.white.opacity(0.22), lineWidth: 0.75)
                        )
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(context.state.qualityBadge)
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(accent.opacity(0.18), in: Capsule())

                        Image(systemName: "waveform")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(context.state.isPlaying ? accent : .white.opacity(0.45))
                    }
                }

                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.trackTitle)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(context.state.artistName)
                            .font(.system(size: 12.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.16)).frame(height: 3.5)
                                Capsule()
                                    .fill(LinearGradient(colors: [.white, accent], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(8, geo.size.width * context.state.progress), height: 3.5)
                            }
                        }
                        .frame(height: 4)

                        HStack(spacing: 28) {
                            Button(intent: PreviousTrackIntent()) {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button(intent: TogglePlaybackIntent()) {
                                Image(systemName: context.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 30, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button(intent: NextTrackIntent()) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                artworkThumbnail(context.state.artworkFileName, accent: accent)
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            } minimal: {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .widgetURL(URL(string: "cadence://nowplaying"))
        }
    }

    private func lockScreenView(_ state: CadencePlaybackAttributes.ContentState) -> some View {
        let accent = colorFromHex(state.primaryHex)

        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                artworkThumbnail(state.artworkFileName, accent: accent)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.2), lineWidth: 0.75))

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.trackTitle)
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(state.artistName)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }

                Spacer()

                Text(state.qualityBadge)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(accent.opacity(0.18), in: Capsule())
            }

            HStack(spacing: 14) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16)).frame(height: 3.5)
                        Capsule()
                            .fill(LinearGradient(colors: [.white, accent], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, geo.size.width * state.progress), height: 3.5)
                    }
                }
                .frame(height: 4)

                HStack(spacing: 16) {
                    Button(intent: PreviousTrackIntent()) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button(intent: TogglePlaybackIntent()) {
                        Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button(intent: NextTrackIntent()) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func artworkThumbnail(_ fileName: String?, accent: Color) -> some View {
        if let fileName,
           let dir = CadenceShared.liveActivityArtworkDirectory,
           let uiImage = UIImage(contentsOfFile: dir.appendingPathComponent(fileName).path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [accent, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "waveform")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(.white)
            }
        }
    }

    private func colorFromHex(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        guard cleaned.count == 6 else { return Color(red: 0.78, green: 0.28, blue: 0.62) }
        return Color(
            .sRGB,
            red: Double((int >> 16) & 0xFF) / 255.0,
            green: Double((int >> 8) & 0xFF) / 255.0,
            blue: Double(int & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}
