import Foundation
import UIKit

@MainActor
public final class LibraryStore: ObservableObject {
    public static let shared = LibraryStore()

    @Published public private(set) var tracks: [Track] = []
    @Published public private(set) var playlists: [Playlist] = []
    @Published public var searchQuery: String = ""
    @Published public var losslessOnlyFilter: Bool = false

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public var musicDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Music", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public var artworkDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Artwork", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var indexURL: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("cadence_library.json")
    }

    private struct LibrarySnapshot: Codable {
        var tracks: [Track]
        var playlists: [Playlist]
    }

    private init() {
        load()
    }

    public var filteredTracks: [Track] {
        tracks.filter { track in
            if losslessOnlyFilter && !track.isLossless {
                return false
            }
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return track.title.lowercased().contains(q)
                || track.artist.lowercased().contains(q)
                || track.album.lowercased().contains(q)
        }
    }

    public var losslessCount: Int {
        tracks.filter(\.isLossless).count
    }

    public var hiResCount: Int {
        tracks.filter(\.isHiRes).count
    }

    public var totalStorageBytes: Int64 {
        tracks.reduce(0) { $0 + $1.fileSizeBytes }
    }

    public func audioURL(for track: Track) -> URL {
        musicDirectory.appendingPathComponent(track.fileName)
    }

    public func artworkURL(for track: Track) -> URL? {
        guard let name = track.artworkFileName else { return nil }
        let url = artworkDirectory.appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    public func importExternalFiles(_ urls: [URL]) async -> [Track] {
        var imported: [Track] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            let ext = url.pathExtension.isEmpty ? "flac" : url.pathExtension.lowercased()
            let destName = "\(UUID().uuidString.prefix(8))_\(url.lastPathComponent)"
            let destURL = musicDirectory.appendingPathComponent(destName)
            do {
                if fileManager.fileExists(atPath: destURL.path) {
                    try fileManager.removeItem(at: destURL)
                }
                try fileManager.copyItem(at: url, to: destURL)
                let track = await buildTrackFromLocalFile(
                    destURL,
                    fileName: destName,
                    provenance: "Imported (\(ext.uppercased()))",
                    sourceURL: nil
                )
                addOrUpdateTrack(track)
                imported.append(track)
            } catch {
                continue
            }
        }
        return imported
    }

    public func ingestDownloadedTrack(
        audioFileURL: URL,
        suggestedFileName: String,
        titleOverride: String?,
        artistOverride: String?,
        albumOverride: String?,
        artworkData: Data?,
        provenance: String,
        sourceURL: String?,
        isTrueLossless: Bool,
        sampleRateOverride: Int? = nil,
        bitDepthOverride: Int? = nil
    ) async throws -> Track {
        let safeName = "\(UUID().uuidString.prefix(8))_\(suggestedFileName)"
        let destURL = musicDirectory.appendingPathComponent(safeName)
        if fileManager.fileExists(atPath: destURL.path) {
            try fileManager.removeItem(at: destURL)
        }
        try fileManager.moveItem(at: audioFileURL, to: destURL)

        var track = await buildTrackFromLocalFile(
            destURL,
            fileName: safeName,
            provenance: provenance,
            sourceURL: sourceURL,
            explicitArtworkData: artworkData
        )
        if let t = titleOverride, !t.isEmpty { track.title = t }
        if let a = artistOverride, !a.isEmpty { track.artist = a }
        if let al = albumOverride, !al.isEmpty { track.album = al }
        if let sr = sampleRateOverride { track.sampleRateHz = sr }
        if let bd = bitDepthOverride { track.bitDepth = bd }
        track.isTrueLossless = isTrueLossless && track.isLossless

        addOrUpdateTrack(track)
        return track
    }

    private func buildTrackFromLocalFile(
        _ fileURL: URL,
        fileName: String,
        provenance: String,
        sourceURL: String?,
        explicitArtworkData: Data? = nil
    ) async -> Track {
        let meta = await MetadataService.extract(from: fileURL)
        let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let finalArtData = explicitArtworkData ?? meta.artworkData
        var artFileName: String?
        var palette = (primary: meta.primaryHex, secondary: meta.secondaryHex)
        if let finalArtData {
            let name = "\(UUID().uuidString.prefix(10)).jpg"
            let artURL = artworkDirectory.appendingPathComponent(name)
            if let img = UIImage(data: finalArtData), let jpeg = img.jpegData(compressionQuality: 0.9) {
                try? jpeg.write(to: artURL)
                artFileName = name
            } else {
                try? finalArtData.write(to: artURL)
                artFileName = name
            }
            palette = MetadataService.extractPaletteHexes(from: finalArtData)
        }

        return Track(
            title: meta.title,
            artist: meta.artist,
            album: meta.album,
            durationSeconds: meta.durationSeconds,
            fileName: fileName,
            artworkFileName: artFileName,
            formatExt: meta.formatExt,
            isLossless: meta.isLossless,
            isTrueLossless: meta.isLossless,
            sampleRateHz: meta.sampleRateHz,
            bitDepth: meta.bitDepth,
            fileSizeBytes: fileSize,
            provenance: provenance,
            sourceURL: sourceURL,
            primaryHex: palette.primary,
            secondaryHex: palette.secondary
        )
    }

    public func addOrUpdateTrack(_ track: Track) {
        if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
            tracks[idx] = track
        } else {
            tracks.insert(track, at: 0)
        }
        save()
    }

    public func toggleFavorite(_ trackID: UUID) {
        guard let idx = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[idx].isFavorite.toggle()
        HapticEngine.shared.favoriteHeart(isLiked: tracks[idx].isFavorite)
        save()
    }

    public func recordPlay(_ trackID: UUID) {
        guard let idx = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[idx].playCount += 1
        tracks[idx].lastPlayedAt = Date()
        save()
    }

    public func deleteTrack(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        try? fileManager.removeItem(at: audioURL(for: track))
        if let artURL = artworkURL(for: track) {
            try? fileManager.removeItem(at: artURL)
        }
        for i in playlists.indices {
            playlists[i].trackIDs.removeAll { $0 == track.id }
        }
        save()
    }

    public func createPlaylist(name: String, subtitle: String = "") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let accents = ["#C8479E", "#3D5FE8", "#E06B3B", "#2EA89C"]
        let color = accents[playlists.count % accents.count]
        playlists.append(Playlist(name: trimmed, subtitle: subtitle, accentHex: color))
        save()
    }

    public func addTrack(_ trackID: UUID, to playlistID: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if !playlists[idx].trackIDs.contains(trackID) {
            playlists[idx].trackIDs.append(trackID)
            save()
        }
    }

    private func save() {
        let snapshot = LibrarySnapshot(tracks: tracks, playlists: playlists)
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let snapshot = try? decoder.decode(LibrarySnapshot.self, from: data) else {
            return
        }
        // Keep only tracks whose audio file exists locally
        tracks = snapshot.tracks.filter { fileManager.fileExists(atPath: audioURL(for: $0).path) }
        playlists = snapshot.playlists
    }
}
