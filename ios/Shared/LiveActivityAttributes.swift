import ActivityKit
import Foundation

public struct CadencePlaybackAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var trackTitle: String
        public var artistName: String
        public var qualityBadge: String
        public var isPlaying: Bool
        public var isLossless: Bool
        public var elapsedSeconds: Double
        public var durationSeconds: Double
        public var artworkFileName: String?
        public var primaryHex: String
        public var secondaryHex: String
        public var updatedAt: Date

        public init(
            trackTitle: String,
            artistName: String,
            qualityBadge: String,
            isPlaying: Bool,
            isLossless: Bool,
            elapsedSeconds: Double,
            durationSeconds: Double,
            artworkFileName: String? = nil,
            primaryHex: String = "#C8479E",
            secondaryHex: String = "#3D5FE8",
            updatedAt: Date = Date()
        ) {
            self.trackTitle = trackTitle
            self.artistName = artistName
            self.qualityBadge = qualityBadge
            self.isPlaying = isPlaying
            self.isLossless = isLossless
            self.elapsedSeconds = elapsedSeconds
            self.durationSeconds = durationSeconds
            self.artworkFileName = artworkFileName
            self.primaryHex = primaryHex
            self.secondaryHex = secondaryHex
            self.updatedAt = updatedAt
        }

        public var progress: Double {
            guard durationSeconds > 0 else { return 0 }
            return min(max(elapsedSeconds / durationSeconds, 0), 1)
        }
    }

    public var sessionID: String

    public init(sessionID: String = UUID().uuidString) {
        self.sessionID = sessionID
    }
}
