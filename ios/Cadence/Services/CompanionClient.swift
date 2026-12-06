import Foundation

public enum CompanionClientError: LocalizedError {
    case invalidBaseURL
    case httpError(Int, String)
    case missingDownloadEndpoint

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL: return "Invalid Companion Server URL"
        case .httpError(let code, let msg): return "Server returned \(code): \(msg)"
        case .missingDownloadEndpoint: return "No downloadable file endpoint returned"
        }
    }
}

public actor CompanionClient {
    public static let shared = CompanionClient()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 180
        return URLSession(configuration: cfg)
    }()

    private func makeRequest(path: String, method: String = "GET", body: [String: Any]? = nil) throws -> URLRequest {
        let rawBase = SharedAppGroupStore.shared.serverBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let base = URL(string: rawBase), let url = URL(string: path, relativeTo: base) else {
            throw CompanionClientError.invalidBaseURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        let token = SharedAppGroupStore.shared.apiToken
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func perform<T: Decodable>(_ req: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw CompanionClientError.httpError(http.statusCode, text)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    public func checkHealth() async throws -> ServerHealth {
        let req = try makeRequest(path: "/api/v1/health")
        return try await perform(req, as: ServerHealth.self)
    }

    public func submitResolve(
        input: String,
        autoDownload: Bool = true,
        preferLossless: Bool = true,
        mode: String = "smart",
        hintTitle: String? = nil,
        hintArtist: String? = nil
    ) async throws -> ResolveJobDTO {
        var payload: [String: Any] = [
            "input": input,
            "auto_download": autoDownload,
            "prefer_lossless": preferLossless,
            "mode": mode
        ]
        if let hintTitle, !hintTitle.isEmpty { payload["hint_title"] = hintTitle }
        if let hintArtist, !hintArtist.isEmpty { payload["hint_artist"] = hintArtist }
        let req = try makeRequest(path: "/api/v1/resolve", method: "POST", body: payload)
        return try await perform(req, as: ResolveJobDTO.self)
    }

    public func getJob(_ jobID: String) async throws -> ResolveJobDTO {
        let req = try makeRequest(path: "/api/v1/jobs/\(jobID)")
        return try await perform(req, as: ResolveJobDTO.self)
    }

    public func listJobs(limit: Int = 40) async throws -> [ResolveJobDTO] {
        let req = try makeRequest(path: "/api/v1/jobs?limit=\(limit)")
        return try await perform(req, as: JobListResponse.self).jobs
    }

    public func selectCandidateAndDownload(jobID: String, candidateID: String) async throws -> ResolveJobDTO {
        let req = try makeRequest(
            path: "/api/v1/jobs/\(jobID)/download",
            method: "POST",
            body: ["candidate_id": candidateID]
        )
        return try await perform(req, as: ResolveJobDTO.self)
    }

    public func deleteJob(_ jobID: String) async throws {
        let req = try makeRequest(path: "/api/v1/jobs/\(jobID)", method: "DELETE")
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CompanionClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    public func listSources() async throws -> [FreeSource] {
        let req = try makeRequest(path: "/api/v1/sources")
        return try await perform(req, as: SourceListResponse.self).sources
    }

    public func addSource(
        name: String,
        kind: FreeSourceKind,
        baseURL: String,
        apiKey: String = "",
        username: String = "",
        password: String = "",
        priority: Int = 25
    ) async throws -> FreeSource {
        let body: [String: Any] = [
            "name": name,
            "kind": kind.rawValue,
            "base_url": baseURL,
            "api_key": apiKey,
            "username": username,
            "password": password,
            "priority": priority,
            "enabled": true
        ]
        let req = try makeRequest(path: "/api/v1/sources", method: "POST", body: body)
        return try await perform(req, as: FreeSource.self)
    }

    public func setSourceEnabled(id: String, enabled: Bool) async throws -> FreeSource {
        let req = try makeRequest(path: "/api/v1/sources/\(id)", method: "PATCH", body: ["enabled": enabled])
        return try await perform(req, as: FreeSource.self)
    }

    public func deleteSource(id: String) async throws {
        let req = try makeRequest(path: "/api/v1/sources/\(id)", method: "DELETE")
        let (_, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CompanionClientError.httpError(http.statusCode, "")
        }
    }

    public func downloadAudioAndArtwork(for job: ResolveJobDTO) async throws -> (audioTempURL: URL, artworkData: Data?) {
        guard let dlEndpoint = job.downloadEndpoint else {
            throw CompanionClientError.missingDownloadEndpoint
        }
        let audioReq = try makeRequest(path: dlEndpoint)
        let (tempURL, response) = try await session.download(for: audioReq)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CompanionClientError.httpError(http.statusCode, "Download failed")
        }

        // Move out of transient URLSession temp location before returning
        let stableTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadence_\(job.id).\(job.formatExt ?? "flac")")
        try? FileManager.default.removeItem(at: stableTemp)
        try FileManager.default.moveItem(at: tempURL, to: stableTemp)

        var artworkData: Data?
        if let artEndpoint = job.artworkEndpoint, let artReq = try? makeRequest(path: artEndpoint) {
            if let (data, artResp) = try? await session.data(for: artReq),
               let http = artResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                artworkData = data
            }
        }
        return (stableTemp, artworkData)
    }
}
