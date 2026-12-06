import SwiftUI
import UIKit

/// Album artwork renderer with graceful nocturnal eclipse fallback when art is absent.
public struct ArtworkView: View {
    public let track: Track?
    public var cornerRadius: CGFloat = 18
    public var showShadow: Bool = true

    @EnvironmentObject private var library: LibraryStore

    public init(track: Track?, cornerRadius: CGFloat = 18, showShadow: Bool = true) {
        self.track = track
        self.cornerRadius = cornerRadius
        self.showShadow = showShadow
    }

    public var body: some View {
        Group {
            if let track,
               let url = library.artworkURL(for: track),
               let uiImage = UIImage(contentsOfFile: url.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                let accent = track.map { Color(hex: $0.primaryHex) } ?? CadenceTheme.copperEclipse
                ZStack {
                    EclipseHorizonBackdrop(accent: accent)
                    Image(systemName: "waveform")
                        .font(.system(size: 26, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
        )
        .shadow(
            color: showShadow ? Color.black.opacity(0.45) : .clear,
            radius: showShadow ? 16 : 0,
            y: showShadow ? 8 : 0
        )
    }
}
