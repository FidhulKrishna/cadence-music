import SwiftUI

@main
struct CadenceApp: App {
    @StateObject private var appState = AppState.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var player = AudioPlayerService.shared
    @StateObject private var downloads = DownloadManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(downloads)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
                .task {
                    await downloads.processPendingShareQueue()
                    await downloads.refreshAll()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task {
                            await downloads.processPendingShareQueue()
                        }
                    }
                }
        }
    }
}
