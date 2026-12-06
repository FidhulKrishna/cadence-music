import Foundation

public struct Track: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var artist: String
    public var album: String
    public var durationSeconds: Double
    public var fileName: String
    public var artworkFileName: String?
    public var formatExt: String
    public var isLossless: Bool
    public var isTrueLossless: Bool
    public var sampleRateHz: Int?
    public var bitDepth: Int?
    public var fileSizeBytes: Int64
    public var provenance: String
    public var sourceURL: String?
    public var primaryHex: String
    public var secondaryHex: String
    public var isFavorite: Bool
    public var playCount: Int
    public var addedAt: Date
    public var lastPlayedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        artist: String = "Unknown Artist",
        album: String = "",
        durationSeconds: Double = 0,
        fileName: String,
        artworkFileName: String? = nil,
        formatExt: String = "flac",
        isLossless: Bool = true,
        isTrueLossless: Bool = true,
        sampleRateHz: Int? = nil,
        bitDepth: Int? = nil,
        fileSizeBytes: Int64 = 0,
        provenance: String = "Local File",
        sourceURL: String? = nil,
        primaryHex: String = "#C8479E",
        secondaryHex: String = "#3D5FE8",
        isFavorite: Bool = false,
        playCount: Int = 0,
        addedAt: Date = Date(),
        lastPlayedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.fileName = fileName
        self.artworkFileName = artworkFileName
        self.formatExt = formatExt.lowercased()
        self.isLossless = isLossless
        self.isTrueLossless = isTrueLossless
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.fileSizeBytes = fileSizeBytes
        self.provenance = provenance
        self.sourceURL = sourceURL
        self.primaryHex = primaryHex
        self.secondaryHex = secondaryHex
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.addedAt = addedAt
        self.lastPlayedAt = lastPlayedAt
    }

    public var qualityBadge: String {
        let ext = formatExt.uppercased()
        if isLossless, let bitDepth, let sampleRateHz {
            let khz = Double(sampleRateHz) / 1000.0
            let khzString = khz.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f", khz)
                : String(format: "%.1f", khz)
            return "\(bitDepth)-bit / \(khzString) kHz \(ext)"
        }
        if isLossless {
            return "Lossless \(ext)"
        }
        return ext
    }

    public var shortQualityBadge: String {
        if isLossless, let bitDepth, let sampleRateHz {
            let khz = Int((Double(sampleRateHz) / 1000.0).rounded())
            return "\(formatExt.uppercased()) \(bitDepth)/\(khz)"
        }
        return formatExt.uppercased()
    }

    public var isHiRes: Bool {
        isLossless && ((bitDepth ?? 16) >= 24 || (sampleRateHz ?? 44100) > 48000)
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}
