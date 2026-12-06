import SwiftUI

public struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var player: AudioPlayerService
    @EnvironmentObject private var downloads: DownloadManager

    public init() {}

    public var body: some View {
        let track = player.currentTrack
        let activeInboxCount = downloads.activeJobs.filter { !$0.isTerminal }.count

        ZStack(alignment: .bottom) {
            DynamicAmbientView(
                primaryHex: track?.primaryHex ?? "#C8479E",
                secondaryHex: track?.secondaryHex ?? "#3D5FE8",
                audioEnergy: player.normalizedEnergy,
                intensity: track != nil ? 0.65 : 0.40
            )

            Group {
                switch appState.selectedTab {
                case .library:
                    LibraryView()
                case .inbox:
                    ResolverInboxView()
                case .sources:
                    SourcesView()
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Mini-Player + Template 2 Liquid Glass Capsule Dock
            VStack(spacing: 10) {
                MiniPlayerView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))

                LiquidGlassTabBar(
                    selectedTab: $appState.selectedTab,
                    inboxBadgeCount: activeInboxCount
                )
            }
            .padding(.bottom, 8)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: player.currentTrack != nil)
        }
        .fullScreenCover(isPresented: $appState.isNowPlayingExpanded) {
            NowPlayingView()
        }
    }
}
