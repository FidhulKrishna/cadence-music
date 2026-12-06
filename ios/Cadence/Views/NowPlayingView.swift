import SwiftUI

public struct NowPlayingView: View {
    @EnvironmentObject private var player: AudioPlayerService
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var isScrubbing: Bool = false
    @State private var scrubTime: Double = 0
    @State private var dragDismissOffset: CGFloat = 0
    @State private var showingProvenanceSheet: Bool = false

    public init() {}

    public var body: some View {
        let track = player.currentTrack
        let primaryHex = track?.primaryHex ?? "#C8479E"
        let secondaryHex = track?.secondaryHex ?? "#3D5FE8"
        let accent = Color(hex: primaryHex)
        let activeTime = isScrubbing ? scrubTime : player.currentTime
        let totalTime = max(player.duration, track?.durationSeconds ?? 1)
        let progress = totalTime > 0 ? min(max(activeTime / totalTime, 0), 1) : 0

        ZStack {
            DynamicAmbientView(
                primaryHex: primaryHex,
                secondaryHex: secondaryHex,
                audioEnergy: player.normalizedEnergy,
                intensity: 0.92
            )

            VStack(spacing: 20) {
                // Top handle & Liquid Glass controls
                VStack(spacing: 12) {
                    Capsule()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: 40, height: 5)

                    HStack {
                        LiquidGlassCircleButton(systemName: "chevron.down") {
                            dismiss()
                        }
                        Spacer()
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(.ultraThinMaterial)
                                    .frame(width: 44, height: 44)
                                    .overlay(Circle().stroke(CadenceTheme.specularGlassStroke, lineWidth: 0.9))
                                AirPlayButton()
                                    .frame(width: 44, height: 44)
                            }
                            LiquidGlassCircleButton(systemName: "info") {
                                showingProvenanceSheet = true
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)

                // Centerpiece Bottom-Glow Dial Hero Card matching ui_now_playing mockup
                LuminousEdgeCard(
                    cornerRadius: 38,
                    glowColor: accent,
                    glowIntensity: 0.95 + player.normalizedEnergy * 0.25
                ) {
                    VStack(spacing: 14) {
                        ZStack {
                            RadialDialScrubber(
                                progress: progress,
                                accentColor: accent,
                                tickCount: 64
                            ) { newFrac in
                                isScrubbing = true
                                scrubTime = newFrac * totalTime
                                player.seek(to: scrubTime)
                            }
                            .frame(width: 248, height: 248)

                            ArtworkView(track: track, cornerRadius: 24, showShadow: true)
                                .frame(width: 152, height: 152)
                                .scaleEffect(player.isPlaying ? (1.0 + player.normalizedEnergy * 0.03) : 0.96)
                                .animation(.spring(response: 0.35, dampingFraction: 0.72), value: player.isPlaying)
                        }
                        .frame(height: 236)

                        // Luminous dot-matrix elapsed time rising out of the bottom rim glow
                        DotMatrixText(
                            CadenceTheme.formatDuration(activeTime),
                            dotSize: 4.5,
                            dotSpacing: 2.1,
                            charSpacing: 6.5,
                            color: .white,
                            glowColor: accent
                        )
                        .padding(.bottom, 16)
                    }
                    .padding(.top, 18)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 26)

                // Track info + Favorite + Lossless Spectrum Pill
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track?.title ?? "Nothing Playing")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(track?.artist ?? "Select a track from your library")
                                .font(.system(size: 16.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)
                        }
                        Spacer()
                        if let track {
                            let isFav = library.tracks.first(where: { $0.id == track.id })?.isFavorite ?? track.isFavorite
                            LiquidGlassCircleButton(
                                systemName: isFav ? "heart.fill" : "heart",
                                size: 42,
                                tint: isFav ? CadenceTheme.plumGlow : .white
                            ) {
                                library.toggleFavorite(track.id)
                            }
                        }
                    }

                    if let track {
                        HStack(spacing: 10) {
                            LosslessBadge(track: track, compact: false)
                            AudioVisualizerView(
                                levels: player.spectrumLevels,
                                isPlaying: player.isPlaying,
                                barCount: 8,
                                accentColor: .white,
                                secondaryColor: accent,
                                height: 18
                            )
                            Spacer()
                            Text("-\(CadenceTheme.formatDuration(max(0, totalTime - activeTime)))")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
                .padding(.horizontal, 26)

                // Minimalist Horizontal Scrubber
                VStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.16))
                                .frame(height: isScrubbing ? 6 : 4)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.white, accent],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, geo.size.width * progress), height: isScrubbing ? 6 : 4)
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    isScrubbing = true
                                    let frac = min(max(val.location.x / max(geo.size.width, 1), 0), 1)
                                    scrubTime = frac * totalTime
                                    HapticEngine.shared.scrubTick()
                                }
                                .onEnded { val in
                                    let frac = min(max(val.location.x / max(geo.size.width, 1), 0), 1)
                                    player.seek(to: frac * totalTime)
                                    isScrubbing = false
                                }
                        )
                    }
                    .frame(height: 22)
                }
                .padding(.horizontal, 26)

                // Tactile Liquid Glass Playback Controls
                HStack(spacing: 38) {
                    Button {
                        player.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width: 52, height: 52)
                    }
                    .buttonStyle(LiquidPressStyle())

                    Button {
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(.ultraThinMaterial)
                                .frame(width: 78, height: 78)
                                .background(Color.white.opacity(0.08), in: Circle())
                                .overlay(
                                    Circle()
                                        .stroke(CadenceTheme.liquidDockStroke, lineWidth: 1.2)
                                )
                                .shadow(color: accent.opacity(0.35), radius: 18, y: 6)

                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: player.isPlaying ? 0 : 2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .buttonStyle(LiquidPressStyle())

                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width: 52, height: 52)
                    }
                    .buttonStyle(LiquidPressStyle())
                }

                // Bottom Utility Row
                HStack {
                    Button {
                        player.toggleShuffle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(player.isShuffled ? accent : .white.opacity(0.55))
                            .frame(width: 44, height: 44)
                    }
                    Spacer()
                    Button {
                        player.cycleRepeatMode()
                    } label: {
                        Image(systemName: player.repeatMode.symbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.55) : accent)
                            .frame(width: 44, height: 44)
                    }
                    Spacer()
                    if let track {
                        ShareLink(item: library.audioURL(for: track)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(width: 44, height: 44)
                        }
                    }
                }
                .padding(.horizontal, 34)
                .padding(.bottom, 10)
            }
            .offset(y: max(0, dragDismissOffset))
            .gesture(
                DragGesture()
                    .onChanged { val in
                        if val.translation.height > 0 {
                            dragDismissOffset = val.translation.height * 0.75
                        }
                    }
                    .onEnded { val in
                        if val.translation.height > 130 {
                            HapticEngine.shared.tabSwitch()
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                dragDismissOffset = 0
                            }
                        }
                    }
            )
        }
        .sheet(isPresented: $showingProvenanceSheet) {
            if let track {
                TrackProvenanceSheet(track: track)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

private struct TrackProvenanceSheet: View {
    let track: Track

    var body: some View {
        ZStack {
            CadenceTheme.oledBlack.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Audio Provenance & Specs")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                SmokedGlassCard(cornerRadius: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        specRow("Format", track.qualityBadge)
                        specRow("Lossless Status", track.isTrueLossless ? "Verified True Lossless" : (track.isLossless ? "Lossless Container (Transcoded)" : "Lossy Master"))
                        specRow("Source", track.provenance)
                        specRow("Album", track.album.isEmpty ? "Single / Unknown" : track.album)
                        specRow("File Size", track.formattedFileSize)
                        specRow("Plays", "\(track.playCount)")
                    }
                    .padding(16)
                }
                Spacer()
            }
            .padding(22)
        }
    }

    private func specRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
            Spacer()
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.trailing)
        }
    }
}
