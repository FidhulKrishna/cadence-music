import Foundation

public struct Playlist: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var subtitle: String
    public var trackIDs: [UUID]
    public var accentHex: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        subtitle: String = "",
        trackIDs: [UUID] = [],
        accentHex: String = "#C8479E",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.trackIDs = trackIDs
        self.accentHex = accentHex
        self.createdAt = createdAt
    }
}
