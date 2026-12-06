import SwiftUI
import UniformTypeIdentifiers

public struct LibraryView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerService
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var shazam = ShazamRecognizer.shared

    @State private var activeCardIndex: Int = 0
    @State private var showingShazamSheet: Bool = false
    @State private var showingSearchField: Bool = false
    @State private var showingNewPlaylistAlert: Bool = false
    @State private var newPlaylistName: String = ""

    public init() {}

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 22) {
                headerBar

                if showingSearchField {
                    searchAndFilterBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                heroCarouselSection

                bentoMetricsGrid

                if !library.tracks.isEmpty {
                    trackListSection
                }

                Color.clear.frame(height: player.currentTrack != nil ? 168 : 104)
            }
            .padding(.top, 8)
        }
        .sheet(isPresented: $showingShazamSheet) {
            ShazamIdentifySheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .alert("New Playlist", isPresented: $showingNewPlaylistAlert) {
            TextField("Playlist name", text: $newPlaylistName)
            Button("Create") {
                library.createPlaylist(name: newPlaylistName)
                newPlaylistName = ""
                HapticEngine.shared.downloadComplete()
            }
            Button("Cancel", role: .cancel) { newPlaylistName = "" }
        }
        .fileImporter(
            isPresented: $appState.showingDocumentImporter,
            allowedContentTypes: [.audio, UTType(filenameExtension: "flac") ?? .audio],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task {
                    let added = await library.importExternalFiles(urls)
                    if let first = added.first {
                        HapticEngine.shared.downloadComplete()
                        player.play(track: first, in: library.tracks)
                    }
                }
            }
        }
    }

    private var headerBar: some View {
        HStack {
            LiquidGlassCircleButton(systemName: "plus") {
                appState.showingDocumentImporter = true
            }
            Spacer()
            Text("Cadence")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Spacer()
            HStack(spacing: 10) {
                LiquidGlassCircleButton(systemName: "shazam.logo.fill") {
                    showingShazamSheet = true
                }
                LiquidGlassCircleButton(systemName: showingSearchField ? "xmark" : "magnifyingglass") {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        showingSearchField.toggle()
                        if !showingSearchField { library.searchQuery = "" }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var searchAndFilterBar: some View {
        VStack(spacing: 10) {
            SmokedGlassCard(cornerRadius: 22) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    TextField("Search FLAC tracks, artists, albums...", text: $library.searchQuery)
                        .font(.system(size: 15, design: .rounded))
                        .foregroundStyle(.white)
                        .tint(CadenceTheme.plumGlow)
                    if !library.searchQuery.isEmpty {
                        Button {
                            library.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            HStack(spacing: 8) {
                filterPill(title: "All (\(library.tracks.count))", active: !library.losslessOnlyFilter) {
                    library.losslessOnlyFilter = false
                }
                filterPill(title: "Lossless (\(library.losslessCount))", active: library.losslessOnlyFilter) {
                    library.losslessOnlyFilter = true
                }
                Spacer()
                Button {
                    showingNewPlaylistAlert = true
                } label: {
                    Label("Playlist", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func filterPill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.tabSwitch()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(active ? .white : .white.opacity(0.65))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(active ? CadenceTheme.plumGlow.opacity(0.45) : Color.white.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .stroke(active ? CadenceTheme.plumGlow.opacity(0.85) : Color.white.opacity(0.14), lineWidth: 0.85)
                )
        }
    }

    private var heroCarouselSection: some View {
        let featuredTracks = Array(library.tracks.prefix(4))
        let cardCount = max(featuredTracks.count, 3)

        return VStack(spacing: 14) {
            TabView(selection: $activeCardIndex) {
                if featuredTracks.isEmpty {
                    emptyCarouselCard(
                        tag: "SHARE SHEET",
                        metric: "FLAC",
                        subtitle: "Share from Instagram, YouTube or Spotify",
                        topColor: CadenceTheme.plumGlow,
                        bottomColor: Color(hex: "#310D2C"),
                        index: 0
                    ) {
                        appState.selectedTab = .inbox
                    }
                    .tag(0)

                    emptyCarouselCard(
                        tag: "FILES & AIRDROP",
                        metric: "24bit",
                        subtitle: "Import local lossless FLAC or ALAC audio",
                        topColor: CadenceTheme.sapphireGlow,
                        bottomColor: Color(hex: "#0A1542"),
                        index: 1
                    ) {
                        appState.showingDocumentImporter = true
                    }
                    .tag(1)

                    emptyCarouselCard(
                        tag: "SHAZAMKIT",
                        metric: "96kHz",
                        subtitle: "Identify any song playing nearby",
                        topColor: CadenceTheme.emberGlow,
                        bottomColor: Color(hex: "#2B0D06"),
                        index: 2
                    ) {
                        showingShazamSheet = true
                    }
                    .tag(2)
                } else {
                    ForEach(Array(featuredTracks.enumerated()), id: \.element.id) { idx, track in
                        trackHeroCard(track: track, index: idx)
                            .tag(idx)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 292)
            .onChange(of: activeCardIndex) { _, _ in
                HapticEngine.shared.tabSwitch()
            }

            // Centered track title + minimal 4-dot pagination matching Template 1
            VStack(spacing: 8) {
                if featuredTracks.indices.contains(activeCardIndex) {
                    let t = featuredTracks[activeCardIndex]
                    Text(t.title)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                } else {
                    Text(emptyTitleForIndex(activeCardIndex))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }

                HStack(spacing: 6) {
                    ForEach(0..<cardCount, id: \.self) { i in
                        Capsule()
                            .fill(i == activeCardIndex ? Color.white : Color.white.opacity(0.28))
                            .frame(width: i == activeCardIndex ? 14 : 6, height: 6)
                            .animation(.spring(response: 0.3, dampingFraction: 0.78), value: activeCardIndex)
                    }
                }
            }
        }
    }

    private func emptyTitleForIndex(_ idx: Int) -> String {
        switch idx {
        case 0: return "Paste or Share Any Song Link"
        case 1: return "Import Local Lossless Files"
        default: return "Identify Music Playing Nearby"
        }
    }

    private func emptyCarouselCard(
        tag: String,
        metric: String,
        subtitle: String,
        topColor: Color,
        bottomColor: Color,
        index: Int,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticEngine.shared.cardTap()
            action()
        } label: {
            carouselShell(topColor: topColor, bottomColor: bottomColor, isAnimating: true) {
                VStack(spacing: 14) {
                    HStack {
                        Text(tag)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Image(systemName: index == 0 ? "sparkles" : (index == 1 ? "arrow.down.doc" : "waveform"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.28), lineWidth: 0.8))
                    }

                    Spacer(minLength: 4)
                    DotMatrixText(metric, dotSize: 4.0, dotSpacing: 2.0, charSpacing: 6.0, color: .white, glowColor: topColor)
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                    Spacer()
                }
            }
        }
        .buttonStyle(LiquidPressStyle())
        .padding(.horizontal, 42)
    }

    private func trackHeroCard(track: Track, index: Int) -> some View {
        let isActiveTrack = player.currentTrack?.id == track.id
        let primary = Color(hex: track.primaryHex)
        let secondary = Color(hex: track.secondaryHex)
        let elapsed = isActiveTrack ? player.currentTime : track.durationSeconds
        let badgeLabel = isActiveTrack && player.isPlaying ? "NOW PLAYING" : track.shortQualityBadge

        return Button {
            HapticEngine.shared.cardTap()
            if isActiveTrack {
                appState.isNowPlayingExpanded = true
            } else {
                player.play(track: track, in: library.tracks)
            }
        } label: {
            carouselShell(
                topColor: primary,
                bottomColor: secondary.opacity(0.45),
                isAnimating: isActiveTrack && player.isPlaying,
                energy: isActiveTrack ? player.normalizedEnergy : 0.2
            ) {
                VStack(spacing: 10) {
                    HStack {
                        Text(badgeLabel)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .tracking(0.9)
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Image(systemName: isActiveTrack && player.isPlaying ? "waveform" : "play.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.28), lineWidth: 0.8))
                    }

                    Spacer(minLength: 2)

                    DotMatrixText(
                        CadenceTheme.formatDuration(elapsed),
                        dotSize: 4.2,
                        dotSpacing: 2.0,
                        charSpacing: 6.5,
                        color: .white,
                        glowColor: primary
                    )

                    Text(track.artist)
                        .font(.system(size: 13.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)

                    Spacer()
                }
            }
        }
        .buttonStyle(LiquidPressStyle())
        .padding(.horizontal, 42)
    }

    private func carouselShell<Content: View>(
        topColor: Color,
        bottomColor: Color,
        isAnimating: Bool,
        energy: Double = 0.25,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            topColor.opacity(0.88),
                            bottomColor.opacity(0.72),
                            Color(hex: "#09070D")
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            ConcentricWaveRings(isAnimating: isAnimating, energy: energy)
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))

            content()
                .padding(20)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.72),
                            topColor.opacity(0.85),
                            Color.white.opacity(0.28)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
        )
        .shadow(color: topColor.opacity(0.32), radius: 24, y: 10)
    }

    private var bentoMetricsGrid: some View {
        let readyCount = downloads.activeJobs.filter { $0.status == "awaiting_selection" || $0.status == "downloading" || $0.status == "identifying" }.count
        let hiResOrBit = library.hiResCount > 0 ? "24-bit" : (library.losslessCount > 0 ? "16-bit" : "24-bit")

        return HStack(spacing: 12) {
            // Left tall FLAC Vault card (Template 1)
            Button {
                HapticEngine.shared.cardTap()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    library.losslessOnlyFilter.toggle()
                }
            } label: {
                SmokedGlassCard(cornerRadius: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("FLAC Vault")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            if library.losslessOnlyFilter {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(CadenceTheme.plumGlow)
                            }
                        }

                        Spacer()

                        DotMatrixText(
                            "\(library.losslessCount)",
                            dotSize: 3.8,
                            dotSpacing: 1.8,
                            charSpacing: 5.5,
                            color: .white
                        )

                        Text(library.losslessOnlyFilter ? "Lossless filter active" : "Lossless tracks")
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))

                        // Dotted meter line at bottom (Template 1)
                        HStack(spacing: 5) {
                            let filledDots = min(14, max(library.losslessCount > 0 ? 4 : 1, library.losslessCount))
                            ForEach(0..<14, id: \.self) { i in
                                Circle()
                                    .fill(i < filledDots ? Color.white : Color.white.opacity(0.22))
                                    .frame(width: 3.5, height: 3.5)
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(LiquidPressStyle())
            .frame(height: 196)

            // Right stacked cards (Template 1 & Template 3)
            VStack(spacing: 12) {
                Button {
                    HapticEngine.shared.cardTap()
                    appState.selectedTab = .inbox
                } label: {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: "#163596"), Color(hex: "#081236")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(CadenceTheme.specularGlassStroke, lineWidth: 0.9)
                            )

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Smart Inbox")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(readyCount > 0 ? "\(readyCount) Active" : "Share Any Song")
                                .font(.system(size: 18, weight: .medium, design: .rounded))
                                .foregroundStyle(Color(hex: "#8BB3FF"))
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 84)
                }
                .buttonStyle(LiquidPressStyle())

                Button {
                    HapticEngine.shared.cardTap()
                    appState.selectedTab = .sources
                } label: {
                    LuminousEdgeCard(cornerRadius: 24, glowColor: CadenceTheme.emberGlow, glowIntensity: 0.78) {
                        ZStack(alignment: .topTrailing) {
                            // Subtle dotted quarter-arc gauge
                            Canvas { ctx, size in
                                let center = CGPoint(x: size.width - 14, y: size.height - 14)
                                for i in 0..<12 {
                                    let angle = Double.pi + (Double(i) / 11.0) * (Double.pi / 2)
                                    let r: CGFloat = 34
                                    let x = center.x + cos(angle) * r
                                    let y = center.y + sin(angle) * r
                                    ctx.fill(
                                        Path(ellipseIn: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)),
                                        with: .color(Color.white.opacity(0.45))
                                    )
                                }
                            }
                            .frame(width: 56, height: 56)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Hi-Res")
                                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.9))
                                Spacer()
                                DotMatrixText(
                                    hiResOrBit,
                                    dotSize: 2.8,
                                    dotSpacing: 1.4,
                                    charSpacing: 4.0,
                                    color: .white,
                                    glowColor: CadenceTheme.emberGlow
                                )
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 100)
                }
                .buttonStyle(LiquidPressStyle())
            }
        }
        .padding(.horizontal, 20)
    }

    private var trackListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(library.losslessOnlyFilter ? "Lossless Library" : "All Tracks")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Text("\(library.filteredTracks.count) tracks")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 20)

            LazyVStack(spacing: 10) {
                ForEach(library.filteredTracks) { track in
                    trackRow(track)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func trackRow(_ track: Track) -> some View {
        let isCurrent = player.currentTrack?.id == track.id
        return Button {
            HapticEngine.shared.cardTap()
            if isCurrent {
                appState.isNowPlayingExpanded = true
            } else {
                player.play(track: track, in: library.filteredTracks)
            }
        } label: {
            SmokedGlassCard(
                cornerRadius: 20,
                tintColor: isCurrent ? Color(hex: track.primaryHex) : .clear
            ) {
                HStack(spacing: 12) {
                    ArtworkView(track: track, cornerRadius: 12, showShadow: false)
                        .frame(width: 50, height: 50)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 13, weight: .regular, design: .rounded))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if isCurrent && player.isPlaying {
                        AudioVisualizerView(
                            levels: player.spectrumLevels,
                            isPlaying: player.isPlaying,
                            barCount: 4,
                            accentColor: .white,
                            secondaryColor: Color(hex: track.primaryHex),
                            height: 16
                        )
                    } else {
                        LosslessBadge(track: track, compact: true)
                    }

                    Button {
                        library.toggleFavorite(track.id)
                    } label: {
                        Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(track.isFavorite ? CadenceTheme.plumGlow : .white.opacity(0.4))
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
        .buttonStyle(LiquidPressStyle())
        .contextMenu {
            Button {
                player.play(track: track, in: library.filteredTracks)
            } label: {
                Label("Play Now", systemImage: "play.fill")
            }
            Button {
                library.toggleFavorite(track.id)
            } label: {
                Label(track.isFavorite ? "Remove Favorite" : "Favorite", systemImage: "heart")
            }
            if !library.playlists.isEmpty {
                Menu("Add to Playlist") {
                    ForEach(library.playlists) { pl in
                        Button(pl.name) {
                            library.addTrack(track.id, to: pl.id)
                            HapticEngine.shared.rigidConfirm()
                        }
                    }
                }
            }
            Button(role: .destructive) {
                library.deleteTrack(track)
                HapticEngine.shared.tabSwitch()
            } label: {
                Label("Delete Local File", systemImage: "trash")
            }
        }
    }
}

private struct ShazamIdentifySheet: View {
    @ObservedObject private var shazam = ShazamRecognizer.shared
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            EclipseHorizonBackdrop(accent: CadenceTheme.emberGlow)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Text("Song Recognition")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Button {
                    shazam.startListening()
                } label: {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 112, height: 112)
                            .overlay(
                                Circle()
                                    .stroke(
                                        shazam.isListening ? CadenceTheme.emberGlow : Color.white.opacity(0.3),
                                        lineWidth: shazam.isListening ? 2.2 : 1.0
                                    )
                            )
                        Image(systemName: "shazam.logo.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(shazam.isListening ? CadenceTheme.emberGlow : .white)
                            .symbolEffect(.pulse, value: shazam.isListening)
                    }
                }
                .buttonStyle(LiquidPressStyle())

                Text(shazam.statusText.isEmpty ? "Tap to listen & auto-search FLAC" : shazam.statusText)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                if let title = shazam.matchedTitle {
                    Button {
                        let artist = shazam.matchedArtist ?? ""
                        let query = artist.isEmpty ? title : "\(artist) - \(title)"
                        Task {
                            _ = await downloads.submitInput(query, hintTitle: title, hintArtist: artist)
                            appState.selectedTab = .inbox
                            dismiss()
                        }
                    } label: {
                        Text("Find FLAC in My Sources")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(CadenceTheme.emberGlow.opacity(0.85), in: Capsule())
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(24)
        }
    }
}
