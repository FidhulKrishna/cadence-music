import CryptoKit
import Foundation

/// Runs smart song identification and free-source FLAC search/download 100% on-device (no server needed).
public actor OnDeviceResolver {
    public static let shared = OnDeviceResolver()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    public func resolve(
        rawInput: String,
        hintTitle: String? = nil,
        hintArtist: String? = nil,
        preferLossless: Bool = true
    ) async -> ResolveJobDTO {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let platform = detectPlatform(trimmed)
        let jobID = "local-\(UUID().uuidString.prefix(8))"
        let now = Date().timeIntervalSince1970

        // Direct audio link (.flac/.m4a/.wav/.mp3)
        if platform == "direct_audio", let directURL = extractFirstURL(trimmed) {
            let name = directURL.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
            let (artist, title) = splitArtistTitle(name)
            let ext = directURL.pathExtension.lowercased()
            let lossless = ["flac", "alac", "wav", "aiff"].contains(ext)
            let identity = TrackIdentityDTO(
                title: title.isEmpty ? "Audio Track" : title,
                artist: artist,
                album: "",
                durationSec: nil,
                isrc: nil,
                artworkURL: nil,
                releaseYear: nil,
                confidence: 0.9,
                sourcePlatform: "direct_audio",
                rawTitle: name
            )
            let cand = SourceCandidateDTO(
                id: "direct-\(UUID().uuidString.prefix(8))",
                sourceID: "direct_url",
                sourceName: "Direct Audio URL",
                sourceType: "direct",
                title: identity.title,
                artist: identity.artist,
                album: "",
                formatExt: ext.isEmpty ? "flac" : ext,
                qualityLabel: "Direct \(ext.uppercased())",
                isLossless: lossless,
                isTrueLossless: lossless,
                sampleRateHz: nil,
                bitDepth: nil,
                sizeBytes: nil,
                durationSec: nil,
                downloadURL: directURL.absoluteString,
                artworkURL: nil,
                matchScore: 1.0,
                provenance: "Direct Audio URL"
            )
            return makeJobDTO(
                id: jobID,
                rawInput: trimmed,
                platform: platform,
                status: "awaiting_selection",
                progress: 0.55,
                message: "Ready to download direct audio",
                identity: identity,
                candidates: [cand],
                now: now
            )
        }

        let identity = await identifyTrack(rawInput: trimmed, platform: platform, hintTitle: hintTitle, hintArtist: hintArtist)
        let sources = SharedAppGroupStore.shared.loadLocalSources().filter(\.enabled)
        let candidates = await searchSources(identity: identity, sources: sources, preferLossless: preferLossless)

        let msg: String
        if !candidates.isEmpty {
            msg = "Found \(candidates.count) source match(es) on-device"
        } else if !identity.title.isEmpty {
            msg = "Identified '\(identity.artist.isEmpty ? identity.title : "\(identity.artist) - \(identity.title)")' — tap Copy to download separately or add more Free Sources"
        } else {
            msg = "Could not identify link metadata"
        }

        return makeJobDTO(
            id: jobID,
            rawInput: trimmed,
            platform: platform,
            status: "awaiting_selection",
            progress: 0.55,
            message: msg,
            identity: identity,
            candidates: candidates,
            now: now
        )
    }

    public func downloadCandidate(_ candidate: SourceCandidateDTO, sources: [LocalSourceEntry]) async throws -> (audioTempURL: URL, artworkData: Data?) {
        guard let url = URL(string: candidate.downloadURL) else {
            throw CompanionClientError.invalidBaseURL
        }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let src = sources.first(where: { $0.id == candidate.sourceID }),
           src.kind == "custom_json", !src.apiKey.isEmpty {
            req.setValue("Bearer \(src.apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (tempURL, response) = try await session.download(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CompanionClientError.httpError(http.statusCode, "Failed to download from \(candidate.sourceName)")
        }

        let ext = candidate.formatExt.isEmpty ? "flac" : candidate.formatExt
        let stableTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadence_ondevice_\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: stableTemp)
        try FileManager.default.moveItem(at: tempURL, to: stableTemp)

        var artworkData: Data?
        if let artStr = candidate.artworkURL, let artURL = URL(string: artStr) {
            artworkData = try? await session.data(from: artURL).0
        }
        return (stableTemp, artworkData)
    }

    // MARK: - Identification

    private func identifyTrack(rawInput: String, platform: String, hintTitle: String?, hintArtist: String?) async -> TrackIdentityDTO {
        if let hintTitle, !hintTitle.trimmingCharacters(in: .whitespaces).isEmpty {
            let base = TrackIdentityDTO(
                title: cleanTitle(hintTitle),
                artist: cleanArtist(hintArtist ?? ""),
                album: "",
                durationSec: nil,
                isrc: nil,
                artworkURL: nil,
                releaseYear: nil,
                confidence: 0.9,
                sourcePlatform: platform,
                rawTitle: hintTitle
            )
            return await enrichWithITunes(base)
        }

        if platform == "text_query" {
            let (artist, title) = splitArtistTitle(rawInput)
            let base = TrackIdentityDTO(
                title: title.isEmpty ? rawInput : title,
                artist: artist,
                album: "",
                durationSec: nil,
                isrc: nil,
                artworkURL: nil,
                releaseYear: nil,
                confidence: artist.isEmpty ? 0.6 : 0.78,
                sourcePlatform: platform,
                rawTitle: rawInput
            )
            return await enrichWithITunes(base)
        }

        if let url = extractFirstURL(rawInput) {
            if platform == "apple_music", let trackID = extractAppleMusicID(url) {
                if let am = await lookupAppleMusic(trackID: trackID) {
                    return am
                }
            }
            if platform == "spotify", let sp = await lookupSpotify(url: url) {
                return await enrichWithITunes(sp)
            }
            if platform == "youtube", let yt = await lookupYouTube(url: url) {
                return await enrichWithITunes(yt)
            }
            if let og = await lookupOpenGraph(url: url, platform: platform) {
                return await enrichWithITunes(og)
            }
        }

        return TrackIdentityDTO(
            title: rawInput,
            artist: "",
            album: "",
            durationSec: nil,
            isrc: nil,
            artworkURL: nil,
            releaseYear: nil,
            confidence: 0.25,
            sourcePlatform: platform,
            rawTitle: rawInput
        )
    }

    private func lookupAppleMusic(trackID: String) async -> TrackIdentityDTO? {
        guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(trackID)") else { return nil }
        guard let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let item = results.first(where: { ($0["trackName"] as? String) != nil }) else {
            return nil
        }
        let durationMs = item["trackTimeMillis"] as? Double
        let art = (item["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
        return TrackIdentityDTO(
            title: item["trackName"] as? String ?? "",
            artist: item["artistName"] as? String ?? "",
            album: item["collectionName"] as? String ?? "",
            durationSec: durationMs.map { $0 / 1000.0 },
            isrc: nil,
            artworkURL: art,
            releaseYear: nil,
            confidence: 0.98,
            sourcePlatform: "apple_music",
            rawTitle: item["trackName"] as? String ?? ""
        )
    }

    private func lookupSpotify(url: URL) async -> TrackIdentityDTO? {
        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url.absoluteString
        var title = ""
        var artist = ""
        var art: String?

        if let oembedURL = URL(string: "https://open.spotify.com/oembed?url=\(encoded)"),
           let (data, _) = try? await session.data(from: oembedURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            title = cleanTitle(json["title"] as? String ?? "")
            art = json["thumbnail_url"] as? String
        }

        if let html = await fetchHTML(url) {
            let meta = extractMetaTags(html)
            if title.isEmpty, let ogTitle = meta["og:title"] {
                title = cleanTitle(ogTitle)
            }
            if let desc = meta["og:description"], desc.contains("·") {
                let first = desc.components(separatedBy: "·").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let cleanedFirst = first.replacingOccurrences(of: #"^Listen to .*? on Spotify\.\s*"#, with: "", options: .regularExpression)
                if !cleanedFirst.isEmpty, !["song", "track", "single"].contains(cleanedFirst.lowercased()) {
                    artist = cleanArtist(cleanedFirst)
                }
            }
            art = art ?? meta["og:image"]
        }

        guard !title.isEmpty else { return nil }
        return TrackIdentityDTO(
            title: title,
            artist: artist,
            album: "",
            durationSec: nil,
            isrc: nil,
            artworkURL: art,
            releaseYear: nil,
            confidence: artist.isEmpty ? 0.72 : 0.92,
            sourcePlatform: "spotify",
            rawTitle: title
        )
    }

    private func lookupYouTube(url: URL) async -> TrackIdentityDTO? {
        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url.absoluteString
        guard let oembedURL = URL(string: "https://www.youtube.com/oembed?url=\(encoded)&format=json"),
              let (data, _) = try? await session.data(from: oembedURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTitle = json["title"] as? String else {
            return await lookupOpenGraph(url: url, platform: "youtube")
        }
        let author = json["author_name"] as? String ?? ""
        let (artist, title) = splitArtistTitle(rawTitle, fallbackArtist: author)
        return TrackIdentityDTO(
            title: title.isEmpty ? rawTitle : title,
            artist: artist,
            album: "",
            durationSec: nil,
            isrc: nil,
            artworkURL: json["thumbnail_url"] as? String,
            releaseYear: nil,
            confidence: artist.isEmpty ? 0.65 : 0.84,
            sourcePlatform: "youtube",
            rawTitle: rawTitle
        )
    }

    private func lookupOpenGraph(url: URL, platform: String) async -> TrackIdentityDTO? {
        guard let html = await fetchHTML(url) else { return nil }
        let meta = extractMetaTags(html)
        let rawTitle = meta["og:title"] ?? ""
        let desc = meta["og:description"] ?? meta["description"] ?? ""
        let art = meta["og:image"]

        // Instagram often formats audio as "Artist · Song"
        for field in [rawTitle, desc] where field.contains("·") {
            let parts = field.components(separatedBy: "·")
            if parts.count >= 2 {
                let candA = cleanArtist(parts[0])
                let candT = cleanTitle(parts[1])
                if !candT.isEmpty, !candT.lowercased().contains("instagram"), !candT.lowercased().contains("original audio") {
                    return TrackIdentityDTO(
                        title: candT,
                        artist: candA,
                        album: "",
                        durationSec: nil,
                        isrc: nil,
                        artworkURL: art,
                        releaseYear: nil,
                        confidence: 0.78,
                        sourcePlatform: platform,
                        rawTitle: rawTitle
                    )
                }
            }
        }

        guard !rawTitle.isEmpty else { return nil }
        let (artist, title) = splitArtistTitle(rawTitle)
        return TrackIdentityDTO(
            title: title.isEmpty ? rawTitle : title,
            artist: artist,
            album: "",
            durationSec: nil,
            isrc: nil,
            artworkURL: art,
            releaseYear: nil,
            confidence: artist.isEmpty ? 0.55 : 0.7,
            sourcePlatform: platform,
            rawTitle: rawTitle
        )
    }

    private func enrichWithITunes(_ identity: TrackIdentityDTO) async -> TrackIdentityDTO {
        let q = [identity.artist, identity.title].filter { !$0.isEmpty }.joined(separator: " ")
        guard let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?term=\(encoded)&entity=song&limit=4"),
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let best = results.first else {
            return identity
        }
        let bestTitle = best["trackName"] as? String ?? identity.title
        let bestArtist = best["artistName"] as? String ?? identity.artist
        // Verify reasonable match before overriding
        let tMatch = bestTitle.lowercased().contains(identity.title.lowercased()) || identity.title.lowercased().contains(bestTitle.lowercased())
        guard tMatch || identity.confidence < 0.7 else { return identity }

        let durationMs = best["trackTimeMillis"] as? Double
        let art = (best["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
        return TrackIdentityDTO(
            title: bestTitle,
            artist: bestArtist,
            album: best["collectionName"] as? String ?? identity.album,
            durationSec: identity.durationSec ?? durationMs.map { $0 / 1000.0 },
            isrc: identity.isrc,
            artworkURL: art ?? identity.artworkURL,
            releaseYear: identity.releaseYear,
            confidence: max(identity.confidence, 0.90),
            sourcePlatform: identity.sourcePlatform,
            rawTitle: identity.rawTitle
        )
    }

    // MARK: - On-Device Source Search

    private func searchSources(identity: TrackIdentityDTO, sources: [LocalSourceEntry], preferLossless: Bool) async -> [SourceCandidateDTO] {
        var all: [SourceCandidateDTO] = []
        for src in sources {
            switch src.kind {
            case "internet_archive":
                all.append(contentsOf: await searchInternetArchive(identity: identity, source: src))
            case "jamendo":
                all.append(contentsOf: await searchJamendo(identity: identity, source: src))
            case "subsonic":
                all.append(contentsOf: await searchSubsonic(identity: identity, source: src))
            case "custom_json":
                all.append(contentsOf: await searchCustomJSON(identity: identity, source: src))
            default:
                break
            }
        }
        return all.sorted { a, b in
            if a.matchScore != b.matchScore { return a.matchScore > b.matchScore }
            if preferLossless && a.isTrueLossless != b.isTrueLossless { return a.isTrueLossless }
            return a.formatExt == "flac" && b.formatExt != "flac"
        }
    }

    private func searchInternetArchive(identity: TrackIdentityDTO, source: LocalSourceEntry) async -> [SourceCandidateDTO] {
        let base = (source.baseURL.isEmpty ? "https://archive.org" : source.baseURL).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let terms = [identity.artist, identity.title].filter { !$0.isEmpty }.joined(separator: " ")
        guard !terms.isEmpty else { return [] }
        let query = "(\(terms)) AND mediatype:(audio OR etree)"
        guard let qEnc = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let searchURL = URL(string: "\(base)/advancedsearch.php?q=\(qEnc)&fl%5B%5D=identifier,title,creator&rows=4&output=json"),
              let (data, _) = try? await session.data(from: searchURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resp = json["response"] as? [String: Any],
              let docs = resp["docs"] as? [[String: Any]] else {
            return []
        }

        var found: [SourceCandidateDTO] = []
        for doc in docs.prefix(3) {
            guard let identifier = doc["identifier"] as? String,
                  let metaURL = URL(string: "\(base)/metadata/\(identifier)"),
                  let (mData, _) = try? await session.data(from: metaURL),
                  let mJson = try? JSONSerialization.jsonObject(with: mData) as? [String: Any],
                  let files = mJson["files"] as? [[String: Any]] else { continue }

            let coverName = files.first(where: {
                let n = ($0["name"] as? String ?? "").lowercased()
                return n.hasSuffix(".jpg") || n.hasSuffix(".png")
            })?["name"] as? String
            let artURL = coverName.flatMap { name in
                let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                return "\(base)/download/\(identifier)/\(enc)"
            }

            let audioFiles = files.filter {
                let n = ($0["name"] as? String ?? "").lowercased()
                return n.hasSuffix(".flac") || n.hasSuffix(".m4a") || n.hasSuffix(".mp3")
            }.sorted {
                let a = ($0["name"] as? String ?? "").lowercased().hasSuffix(".flac")
                let b = ($1["name"] as? String ?? "").lowercased().hasSuffix(".flac")
                return a && !b
            }

            for f in audioFiles.prefix(6) {
                guard let fname = f["name"] as? String else { continue }
                let ext = URL(fileURLWithPath: fname).pathExtension.lowercased()
                let tTitle = (f["title"] as? String) ?? URL(fileURLWithPath: fname).deletingPathExtension().lastPathComponent
                let tArtist = (f["artist"] as? String) ?? (doc["creator"] as? String) ?? identity.artist
                let score = simpleMatchScore(identity: identity, candTitle: tTitle, candArtist: tArtist, isLossless: ext == "flac")
                if audioFiles.count > 2 && score < 0.35 { continue }

                let fEnc = fname.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fname
                found.append(
                    SourceCandidateDTO(
                        id: "ia-\(UUID().uuidString.prefix(8))",
                        sourceID: source.id,
                        sourceName: source.name,
                        sourceType: source.kind,
                        title: tTitle,
                        artist: tArtist,
                        album: (f["album"] as? String) ?? (doc["title"] as? String ?? ""),
                        formatExt: ext,
                        qualityLabel: ext == "flac" ? "Lossless FLAC" : ext.uppercased(),
                        isLossless: ext == "flac",
                        isTrueLossless: ext == "flac",
                        sampleRateHz: nil,
                        bitDepth: nil,
                        sizeBytes: Int64(f["size"] as? String ?? ""),
                        durationSec: nil,
                        downloadURL: "\(base)/download/\(identifier)/\(fEnc)",
                        artworkURL: artURL,
                        matchScore: score,
                        provenance: "Internet Archive (\(identifier))"
                    )
                )
            }
        }
        return found
    }

    private func searchJamendo(identity: TrackIdentityDTO, source: LocalSourceEntry) async -> [SourceCandidateDTO] {
        guard !source.apiKey.isEmpty else { return [] }
        let base = (source.baseURL.isEmpty ? "https://api.jamendo.com/v3.0" : source.baseURL).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let q = [identity.artist, identity.title].filter { !$0.isEmpty }.joined(separator: " ")
        guard let qEnc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(base)/tracks/?client_id=\(source.apiKey)&format=json&limit=6&search=\(qEnc)&audioformat=flac"),
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return [] }

        return results.compactMap { item in
            guard let dl = (item["audiodownload"] as? String) ?? (item["audio"] as? String), !dl.isEmpty else { return nil }
            let ext = dl.lowercased().contains("flac") ? "flac" : "mp3"
            let title = item["name"] as? String ?? identity.title
            let artist = item["artist_name"] as? String ?? identity.artist
            return SourceCandidateDTO(
                id: "jam-\(UUID().uuidString.prefix(8))",
                sourceID: source.id,
                sourceName: source.name,
                sourceType: source.kind,
                title: title,
                artist: artist,
                album: item["album_name"] as? String ?? "",
                formatExt: ext,
                qualityLabel: ext == "flac" ? "Lossless FLAC" : "MP3",
                isLossless: ext == "flac",
                isTrueLossless: ext == "flac",
                sampleRateHz: ext == "flac" ? 44100 : nil,
                bitDepth: ext == "flac" ? 16 : nil,
                sizeBytes: nil,
                durationSec: item["duration"] as? Double,
                downloadURL: dl,
                artworkURL: (item["album_image"] as? String) ?? (item["image"] as? String),
                matchScore: simpleMatchScore(identity: identity, candTitle: title, candArtist: artist, isLossless: ext == "flac"),
                provenance: "Jamendo CC"
            )
        }
    }

    private func searchSubsonic(identity: TrackIdentityDTO, source: LocalSourceEntry) async -> [SourceCandidateDTO] {
        guard !source.baseURL.isEmpty, !source.username.isEmpty, !source.password.isEmpty else { return [] }
        let base = source.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let salt = String(UUID().uuidString.prefix(8))
        let digest = Insecure.MD5.hash(data: Data((source.password + salt).utf8))
        let token = digest.map { String(format: "%02x", $0) }.joined()
        let q = [identity.artist, identity.title].filter { !$0.isEmpty }.joined(separator: " ")
        guard let qEnc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let uEnc = source.username.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(base)/rest/search3.view?u=\(uEnc)&t=\(token)&s=\(salt)&v=1.16.1&c=Cadence&f=json&query=\(qEnc)&songCount=8"),
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = json["subsonic-response"] as? [String: Any],
              let sr3 = sub["searchResult3"] as? [String: Any],
              let songs = sr3["song"] as? [[String: Any]] else {
            return []
        }

        return songs.compactMap { s in
            guard let id = s["id"] as? String else { return nil }
            let ext = (s["suffix"] as? String ?? "flac").lowercased()
            let lossless = ["flac", "alac", "wav", "aiff"].contains(ext)
            let dl = "\(base)/rest/download.view?u=\(uEnc)&t=\(token)&s=\(salt)&v=1.16.1&c=Cadence&id=\(id)"
            let art = (s["coverArt"] as? String).map { "\(base)/rest/getCoverArt.view?u=\(uEnc)&t=\(token)&s=\(salt)&v=1.16.1&c=Cadence&size=1000&id=\($0)" }
            let title = s["title"] as? String ?? identity.title
            let artist = s["artist"] as? String ?? identity.artist
            return SourceCandidateDTO(
                id: "sub-\(UUID().uuidString.prefix(8))",
                sourceID: source.id,
                sourceName: source.name,
                sourceType: source.kind,
                title: title,
                artist: artist,
                album: s["album"] as? String ?? "",
                formatExt: ext,
                qualityLabel: lossless ? "Lossless \(ext.uppercased())" : ext.uppercased(),
                isLossless: lossless,
                isTrueLossless: lossless,
                sampleRateHz: s["samplingRate"] as? Int,
                bitDepth: s["bitDepth"] as? Int,
                sizeBytes: (s["size"] as? NSNumber)?.int64Value,
                durationSec: s["duration"] as? Double,
                downloadURL: dl,
                artworkURL: art,
                matchScore: simpleMatchScore(identity: identity, candTitle: title, candArtist: artist, isLossless: lossless),
                provenance: "Subsonic (\(source.name))"
            )
        }
    }

    private func searchCustomJSON(identity: TrackIdentityDTO, source: LocalSourceEntry) async -> [SourceCandidateDTO] {
        guard !source.baseURL.isEmpty else { return [] }
        let query = [identity.artist, identity.title].filter { !$0.isEmpty }.joined(separator: " - ")
        let qEnc = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let tEnc = identity.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let aEnc = identity.artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        let urlStr: String
        if source.baseURL.contains("{query}") || source.baseURL.contains("{title}") || source.baseURL.contains("{artist}") {
            urlStr = source.baseURL
                .replacingOccurrences(of: "{query}", with: qEnc)
                .replacingOccurrences(of: "{title}", with: tEnc)
                .replacingOccurrences(of: "{artist}", with: aEnc)
        } else {
            let sep = source.baseURL.contains("?") ? "&" : "?"
            urlStr = "\(source.baseURL)\(sep)q=\(qEnc)&title=\(tEnc)&artist=\(aEnc)"
        }
        guard let url = URL(string: urlStr) else { return [] }
        var req = URLRequest(url: url)
        if !source.apiKey.isEmpty {
            req.setValue("Bearer \(source.apiKey)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, _) = try? await session.data(for: req),
              let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }

        let items: [[String: Any]]
        if let arr = raw as? [[String: Any]] {
            items = arr
        } else if let dict = raw as? [String: Any] {
            items = (dict["results"] as? [[String: Any]]) ?? (dict["tracks"] as? [[String: Any]]) ?? (dict["items"] as? [[String: Any]]) ?? []
        } else {
            items = []
        }

        return items.compactMap { item in
            guard let dl = (item["download_url"] as? String) ?? (item["url"] as? String), !dl.isEmpty else { return nil }
            let ext = (item["format"] as? String ?? URL(fileURLWithPath: dl).pathExtension).lowercased()
            let lossless = (item["lossless"] as? Bool) ?? ["flac", "alac", "wav", "aiff"].contains(ext)
            let title = item["title"] as? String ?? identity.title
            let artist = item["artist"] as? String ?? identity.artist
            return SourceCandidateDTO(
                id: "cust-\(UUID().uuidString.prefix(8))",
                sourceID: source.id,
                sourceName: source.name,
                sourceType: source.kind,
                title: title,
                artist: artist,
                album: item["album"] as? String ?? "",
                formatExt: ext.isEmpty ? "flac" : ext,
                qualityLabel: item["quality_label"] as? String ?? (lossless ? "Lossless \(ext.uppercased())" : ext.uppercased()),
                isLossless: lossless,
                isTrueLossless: (item["true_lossless"] as? Bool) ?? lossless,
                sampleRateHz: item["sample_rate"] as? Int,
                bitDepth: item["bit_depth"] as? Int,
                sizeBytes: (item["size_bytes"] as? NSNumber)?.int64Value,
                durationSec: item["duration"] as? Double,
                downloadURL: dl,
                artworkURL: item["artwork_url"] as? String,
                matchScore: simpleMatchScore(identity: identity, candTitle: title, candArtist: artist, isLossless: lossless),
                provenance: "Custom Source (\(source.name))"
            )
        }
    }

    // MARK: - Helpers

    private func fetchHTML(_ url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await session.data(for: req) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func extractMetaTags(_ html: String) -> [String: String] {
        var map: [String: String] = [:]
        let pattern = #"<meta[^>]+(?:property|name)=["']([^"']+)["'][^>]+content=["']([^"']*)["']"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                if let r1 = Range(match.range(at: 1), in: html),
                   let r2 = Range(match.range(at: 2), in: html) {
                    let key = html[r1].lowercased()
                    if map[key] == nil {
                        map[key] = String(html[r2])
                    }
                }
            }
        }
        return map
    }

    private func extractFirstURL(_ text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector?.firstMatch(in: text, range: range)?.url
    }

    private func detectPlatform(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("spotify.com") || lower.contains("spotify:track:") { return "spotify" }
        if lower.contains("youtube.com") || lower.contains("youtu.be") { return "youtube" }
        if lower.contains("instagram.com") || lower.contains("instagr.am") { return "instagram" }
        if lower.contains("music.apple.com") || lower.contains("itunes.apple.com") { return "apple_music" }
        if lower.contains("soundcloud.com") { return "soundcloud" }
        if lower.contains("bandcamp.com") { return "bandcamp" }
        if [".flac", ".m4a", ".wav", ".aiff", ".mp3"].contains(where: { lower.contains($0) }) && lower.contains("http") {
            return "direct_audio"
        }
        return extractFirstURL(text) != nil ? "unknown" : "text_query"
    }

    private func extractAppleMusicID(_ url: URL) -> String? {
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let i = comps.queryItems?.first(where: { $0.name == "i" })?.value {
            return i
        }
        let last = url.lastPathComponent
        return last.allSatisfy(\.isNumber) && !last.isEmpty ? last : nil
    }

    private func cleanTitle(_ raw: String) -> String {
        var s = raw
        let patterns = [
            #"\((?:official\s*(?:music\s*)?video|official\s*audio|lyric\s*video|lyrics?|audio|hd|4k|hq|visualizer|remaster(?:ed)?(?:\s*\d{4})?)\)"#,
            #"\[(?:official\s*(?:music\s*)?video|official\s*audio|lyric\s*video|lyrics?|audio|hd|4k|hq|visualizer|remaster(?:ed)?(?:\s*\d{4})?)\]"#
        ]
        for p in patterns {
            s = s.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—|"))
    }

    private func cleanArtist(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: #"\s*-\s*Topic$"#, with: "", options: [.regularExpression, .caseInsensitive])
        if s.count > 4 {
            s = s.replacingOccurrences(of: #"VEVO$"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func splitArtistTitle(_ raw: String, fallbackArtist: String = "") -> (String, String) {
        let cleaned = cleanTitle(raw)
        for sep in [" - ", " – ", " — ", " · "] {
            if let range = cleaned.range(of: sep) {
                let left = cleanArtist(String(cleaned[..<range.lowerBound]))
                let right = cleanTitle(String(cleaned[range.upperBound...]))
                if !left.isEmpty && !right.isEmpty {
                    return (left, right)
                }
            }
        }
        return (cleanArtist(fallbackArtist), cleaned)
    }

    private func simpleMatchScore(identity: TrackIdentityDTO, candTitle: String, candArtist: String, isLossless: Bool) -> Double {
        let t1 = identity.title.lowercased()
        let t2 = candTitle.lowercased()
        let a1 = identity.artist.lowercased()
        let a2 = candArtist.lowercased()
        var score = 0.0
        if t1 == t2 { score += 0.50 }
        else if t2.contains(t1) || t1.contains(t2) { score += 0.36 }
        if !a1.isEmpty {
            if a1 == a2 { score += 0.38 }
            else if a2.contains(a1) || a1.contains(a2) { score += 0.25 }
        } else {
            score += 0.25
        }
        if isLossless { score += 0.10 }
        return min(1.0, score)
    }

    private func makeJobDTO(
        id: String,
        rawInput: String,
        platform: String,
        status: String,
        progress: Double,
        message: String,
        identity: TrackIdentityDTO,
        candidates: [SourceCandidateDTO],
        now: Double
    ) -> ResolveJobDTO {
        ResolveJobDTO(
            id: id,
            rawInput: rawInput,
            platform: platform,
            mode: "smart",
            autoDownload: false,
            preferLossless: true,
            status: status,
            progress: progress,
            message: message,
            identity: identity,
            candidates: candidates,
            selectedCandidateID: nil,
            fileName: nil,
            formatExt: nil,
            isLossless: false,
            isTrueLossless: false,
            sampleRateHz: nil,
            bitDepth: nil,
            sizeBytes: nil,
            durationSec: identity.durationSec,
            provenance: nil,
            hasFile: false,
            hasArtwork: false,
            downloadEndpoint: nil,
            artworkEndpoint: nil,
            error: nil,
            createdAt: now,
            updatedAt: now
        )
    }
}
