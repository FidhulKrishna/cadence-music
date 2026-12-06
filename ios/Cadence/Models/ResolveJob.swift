import Foundation

public struct TrackIdentityDTO: Codable, Hashable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let durationSec: Double?
    public let isrc: String?
    public let artworkURL: String?
    public let releaseYear: Int?
    public let confidence: Double
    public let sourcePlatform: String
    public let rawTitle: String

    enum CodingKeys: String, CodingKey {
        case title, artist, album, isrc, confidence
        case durationSec = "duration_sec"
        case artworkURL = "artwork_url"
        case releaseYear = "release_year"
        case sourcePlatform = "source_platform"
        case rawTitle = "raw_title"
    }
}

public struct SourceCandidateDTO: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let sourceID: String
    public let sourceName: String
    public let sourceType: String
    public let title: String
    public let artist: String
    public let album: String
    public let formatExt: String
    public let qualityLabel: String
    public let isLossless: Bool
    public let isTrueLossless: Bool
    public let sampleRateHz: Int?
    public let bitDepth: Int?
    public let sizeBytes: Int64?
    public let durationSec: Double?
    public let downloadURL: String
    public let artworkURL: String?
    public let matchScore: Double
    public let provenance: String

    enum CodingKeys: String, CodingKey {
        case id, title, artist, album, provenance
        case sourceID = "source_id"
        case sourceName = "source_name"
        case sourceType = "source_type"
        case formatExt = "format_ext"
        case qualityLabel = "quality_label"
        case isLossless = "is_lossless"
        case isTrueLossless = "is_true_lossless"
        case sampleRateHz = "sample_rate_hz"
        case bitDepth = "bit_depth"
        case sizeBytes = "size_bytes"
        case durationSec = "duration_sec"
        case downloadURL = "download_url"
        case artworkURL = "artwork_url"
        case matchScore = "match_score"
    }
}

public struct ResolveJobDTO: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let rawInput: String
    public let platform: String
    public let mode: String
    public let autoDownload: Bool
    public let preferLossless: Bool
    public let status: String
    public let progress: Double
    public let message: String
    public let identity: TrackIdentityDTO?
    public let candidates: [SourceCandidateDTO]
    public let selectedCandidateID: String?
    public let fileName: String?
    public let formatExt: String?
    public let isLossless: Bool
    public let isTrueLossless: Bool
    public let sampleRateHz: Int?
    public let bitDepth: Int?
    public let sizeBytes: Int64?
    public let durationSec: Double?
    public let provenance: String?
    public let hasFile: Bool
    public let hasArtwork: Bool
    public let downloadEndpoint: String?
    public let artworkEndpoint: String?
    public let error: String?
    public let createdAt: Double
    public let updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case id, platform, mode, status, progress, message, identity, candidates, provenance, error
        case rawInput = "raw_input"
        case autoDownload = "auto_download"
        case preferLossless = "prefer_lossless"
        case selectedCandidateID = "selected_candidate_id"
        case fileName = "file_name"
        case formatExt = "format_ext"
        case isLossless = "is_lossless"
        case isTrueLossless = "is_true_lossless"
        case sampleRateHz = "sample_rate_hz"
        case bitDepth = "bit_depth"
        case sizeBytes = "size_bytes"
        case durationSec = "duration_sec"
        case hasFile = "has_file"
        case hasArtwork = "has_artwork"
        case downloadEndpoint = "download_endpoint"
        case artworkEndpoint = "artwork_endpoint"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public var isTerminal: Bool {
        status == "completed" || status == "failed"
    }
}

public struct JobListResponse: Codable, Sendable {
    public let jobs: [ResolveJobDTO]
}

public struct LibraryTrackListResponse: Codable, Sendable {
    public let tracks: [ResolveJobDTO]
}
