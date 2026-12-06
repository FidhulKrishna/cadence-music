import Foundation
import SwiftUI

public enum CadenceTab: String, CaseIterable, Identifiable, Sendable {
    case library
    case inbox
    case sources
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .library: return "Library"
        case .inbox: return "Inbox"
        case .sources: return "Sources"
        case .settings: return "Settings"
        }
    }

    public var iconName: String {
        switch self {
        case .library: return "music.note.house.fill"
        case .inbox: return "sparkles"
        case .sources: return "dot.radiowaves.left.and.right"
        case .settings: return "slider.horizontal.3"
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var selectedTab: CadenceTab = .library
    @Published public var isNowPlayingExpanded: Bool = false
    @Published public var showingDocumentImporter: Bool = false
    @Published public var prefilledResolveInput: String = ""

    private init() {
        AudioPlayerService.shared.configure(
            trackURLResolver: { track in
                LibraryStore.shared.audioURL(for: track)
            },
            artworkURLResolver: { track in
                LibraryStore.shared.artworkURL(for: track)
            },
            onTrackPlayed: { trackID in
                LibraryStore.shared.recordPlay(trackID)
            }
        )
    }

    public func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            Task {
                let imported = await LibraryStore.shared.importExternalFiles([url])
                if let first = imported.first {
                    HapticEngine.shared.downloadComplete()
                    AudioPlayerService.shared.play(track: first, in: LibraryStore.shared.tracks)
                    selectedTab = .library
                }
            }
            return
        }
        guard url.scheme?.lowercased() == CadenceShared.urlScheme else { return }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let host = components.host?.lowercased() ?? ""
        if host == "resolve" || host == "import" {
            let sharedInput = components.queryItems?.first(where: { $0.name == "url" || $0.name == "input" })?.value ?? ""
            selectedTab = .inbox
            if !sharedInput.isEmpty {
                prefilledResolveInput = sharedInput
                Task {
                    _ = await DownloadManager.shared.submitInput(sharedInput)
                }
            } else {
                Task {
                    await DownloadManager.shared.processPendingShareQueue()
                }
            }
        } else if host == "nowplaying" {
            if AudioPlayerService.shared.currentTrack != nil {
                isNowPlayingExpanded = true
            }
        }
    }
}
