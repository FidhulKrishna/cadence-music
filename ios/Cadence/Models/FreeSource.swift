import Foundation

public enum FreeSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case localFolder = "local_folder"
    case internetArchive = "internet_archive"
    case jamendo = "jamendo"
    case subsonic = "subsonic"
    case customJSON = "custom_json"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .localFolder: return "Companion Library"
        case .internetArchive: return "Internet Archive (Open FLAC)"
        case .jamendo: return "Jamendo Creative Commons"
        case .subsonic: return "Navidrome / OpenSubsonic"
        case .customJSON: return "Custom Free JSON API"
        }
    }

    public var symbolName: String {
        switch self {
        case .localFolder: return "internaldrive"
        case .internetArchive: return "archivebox"
        case .jamendo: return "waveform.circle"
        case .subsonic: return "server.rack"
        case .customJSON: return "curlybraces"
        }
    }
}

public struct FreeSource: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var kind: String
    public var enabled: Bool
    public var priority: Int
    public var baseURL: String
    public var hasAPIKey: Bool?
    public var username: String?
    public var hasPassword: Bool?
    public var extra: [String: String]?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, enabled, priority, username, extra
        case baseURL = "base_url"
        case hasAPIKey = "has_api_key"
        case hasPassword = "has_password"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(String.self, forKey: .kind)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        priority = try container.decode(Int.self, forKey: .priority)
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        hasAPIKey = try container.decodeIfPresent(Bool.self, forKey: .hasAPIKey)
        username = try container.decodeIfPresent(String.self, forKey: .username)
        hasPassword = try container.decodeIfPresent(Bool.self, forKey: .hasPassword)
        if let rawExtra = try? container.decodeIfPresent([String: String].self, forKey: .extra) {
            extra = rawExtra
        } else {
            extra = nil
        }
    }

    public var parsedKind: FreeSourceKind {
        FreeSourceKind(rawValue: kind) ?? .customJSON
    }
}

public struct SourceListResponse: Codable, Sendable {
    public let sources: [FreeSource]
}

public struct ServerHealth: Codable, Sendable {
    public let status: String
    public let service: String
    public let version: String
    public let authRequired: Bool
    public let capabilities: [String: Bool]
    public let allowVideoAudioExtraction: Bool
    public let completedTracks: Int

    enum CodingKeys: String, CodingKey {
        case status, service, version, capabilities
        case authRequired = "auth_required"
        case allowVideoAudioExtraction = "allow_video_audio_extraction"
        case completedTracks = "completed_tracks"
    }
}
