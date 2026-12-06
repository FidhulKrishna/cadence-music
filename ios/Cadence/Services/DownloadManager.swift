import Foundation
import SwiftUI

@MainActor
public final class DownloadManager: ObservableObject {
    public static let shared = DownloadManager()

    @Published public private(set) var activeJobs: [ResolveJobDTO] = []
    @Published public private(set) var serverHealth: ServerHealth?
    @Published public private(set) var serverSources: [FreeSource] = []
    @Published public private(set) var localSources: [LocalSourceEntry] = []
    @Published public private(set) var isRefreshing: Bool = false
    @Published public var lastBannerError: String?

    private var pollingTasks: [String: Task<Void, Never>] = [:]
    private var ingestedJobIDs: Set<String> = []

    private init() {
        localSources = SharedAppGroupStore.shared.loadLocalSources()
        registerShareInboxObserver()
    }

    public var isCompanionEnabled: Bool {
        SharedAppGroupStore.shared.useCompanionServer
    }

    private func registerShareInboxObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, obs, _, _, _ in
                guard let obs else { return }
                let mgr = Unmanaged<DownloadManager>.fromOpaque(obs).takeUnretainedValue()
                Task { @MainActor in
                    await mgr.processPendingShareQueue()
                }
            },
            CadenceShared.DarwinNotification.sharedInboxUpdated as CFString,
            nil,
            .deliverImmediately
        )
    }

    public func refreshAll() async {
        isRefreshing = true
        defer { isRefreshing = false }
        lastBannerError = nil
        localSources = SharedAppGroupStore.shared.loadLocalSources()

        guard SharedAppGroupStore.shared.useCompanionServer else {
            self.serverHealth = nil
            self.serverSources = []
            return
        }

        do {
            async let health = CompanionClient.shared.checkHealth()
            async let jobs = CompanionClient.shared.listJobs()
            async let sources = CompanionClient.shared.listSources()
            self.serverHealth = try await health
            let loadedJobs = try await jobs
            // Merge server jobs while preserving local on-device jobs
            let localOnly = self.activeJobs.filter { $0.id.hasPrefix("local-") }
            self.activeJobs = loadedJobs + localOnly
            self.serverSources = try await sources

            for job in loadedJobs where !job.isTerminal {
                startPolling(jobID: job.id)
            }
        } catch {
            self.serverHealth = nil
            self.lastBannerError = error.localizedDescription
        }
    }

    public func submitInput(
        _ rawInput: String,
        mode: String = "smart",
        autoDownload: Bool? = nil,
        hintTitle: String? = nil,
        hintArtist: String? = nil
    ) async -> ResolveJobDTO? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lastBannerError = nil

        let shouldAuto = autoDownload ?? SharedAppGroupStore.shared.autoDownloadSharedLinks
        let preferLossless = SharedAppGroupStore.shared.preferLossless

        if SharedAppGroupStore.shared.useCompanionServer {
            do {
                let job = try await CompanionClient.shared.submitResolve(
                    input: trimmed,
                    autoDownload: shouldAuto,
                    preferLossless: preferLossless,
                    mode: mode,
                    hintTitle: hintTitle,
                    hintArtist: hintArtist
                )
                upsertJob(job)
                HapticEngine.shared.cardTap()
                if !job.isTerminal {
                    startPolling(jobID: job.id)
                } else if job.status == "completed" {
                    await ingestCompletedJob(job)
                }
                return job
            } catch {
                // Fall through cleanly to on-device resolver if companion server is unreachable
                lastBannerError = "Companion unreachable — resolved on-device instead"
            }
        }

        // 100% On-Device Identification & Open Source Lookup
        let resolved = await OnDeviceResolver.shared.resolve(
            rawInput: trimmed,
            hintTitle: hintTitle,
            hintArtist: hintArtist,
            preferLossless: preferLossless
        )
        upsertJob(resolved)
        HapticEngine.shared.cardTap()

        if shouldAuto, let best = resolved.candidates.first, best.matchScore >= 0.55 {
            await downloadOnDeviceCandidate(job: resolved, candidate: best)
        }
        return resolved
    }

    public func selectCandidate(jobID: String, candidateID: String) async {
        if jobID.hasPrefix("local-"),
           let job = activeJobs.first(where: { $0.id == jobID }),
           let cand = job.candidates.first(where: { $0.id == candidateID }) {
            await downloadOnDeviceCandidate(job: job, candidate: cand)
            return
        }

        do {
            let updated = try await CompanionClient.shared.selectCandidateAndDownload(
                jobID: jobID,
                candidateID: candidateID
            )
            upsertJob(updated)
            HapticEngine.shared.cardTap()
            startPolling(jobID: updated.id)
        } catch {
            lastBannerError = error.localizedDescription
            HapticEngine.shared.error()
        }
    }

    private func downloadOnDeviceCandidate(job: ResolveJobDTO, candidate: SourceCandidateDTO) async {
        let downloading = ResolveJobDTO(
            id: job.id,
            rawInput: job.rawInput,
            platform: job.platform,
            mode: job.mode,
            autoDownload: job.autoDownload,
            preferLossless: job.preferLossless,
            status: "downloading",
            progress: 0.65,
            message: "Downloading \(candidate.qualityLabel) from \(candidate.sourceName)",
            identity: job.identity,
            candidates: job.candidates,
            selectedCandidateID: candidate.id,
            fileName: nil,
            formatExt: candidate.formatExt,
            isLossless: candidate.isLossless,
            isTrueLossless: candidate.isTrueLossless,
            sampleRateHz: candidate.sampleRateHz,
            bitDepth: candidate.bitDepth,
            sizeBytes: candidate.sizeBytes,
            durationSec: candidate.durationSec,
            provenance: candidate.provenance,
            hasFile: false,
            hasArtwork: false,
            downloadEndpoint: nil,
            artworkEndpoint: nil,
            error: nil,
            createdAt: job.createdAt,
            updatedAt: Date().timeIntervalSince1970
        )
        upsertJob(downloading)

        do {
            let sources = SharedAppGroupStore.shared.loadLocalSources()
            let (audioTemp, artData) = try await OnDeviceResolver.shared.downloadCandidate(candidate, sources: sources)
            let baseName = "\(candidate.artist.isEmpty ? "" : "\(candidate.artist) - ")\(candidate.title).\(candidate.formatExt)"
            let track = try await LibraryStore.shared.ingestDownloadedTrack(
                audioFileURL: audioTemp,
                suggestedFileName: baseName,
                titleOverride: candidate.title,
                artistOverride: candidate.artist.isEmpty ? job.identity?.artist : candidate.artist,
                albumOverride: candidate.album.isEmpty ? job.identity?.album : candidate.album,
                artworkData: artData,
                provenance: candidate.provenance,
                sourceURL: job.rawInput,
                isTrueLossless: candidate.isTrueLossless,
                sampleRateOverride: candidate.sampleRateHz,
                bitDepthOverride: candidate.bitDepth
            )

            let completed = ResolveJobDTO(
                id: job.id,
                rawInput: job.rawInput,
                platform: job.platform,
                mode: job.mode,
                autoDownload: job.autoDownload,
                preferLossless: job.preferLossless,
                status: "completed",
                progress: 1.0,
                message: "Saved \(track.qualityBadge) to Library",
                identity: job.identity,
                candidates: job.candidates,
                selectedCandidateID: candidate.id,
                fileName: track.fileName,
                formatExt: track.formatExt,
                isLossless: track.isLossless,
                isTrueLossless: track.isTrueLossless,
                sampleRateHz: track.sampleRateHz,
                bitDepth: track.bitDepth,
                sizeBytes: track.fileSizeBytes,
                durationSec: track.durationSeconds,
                provenance: track.provenance,
                hasFile: true,
                hasArtwork: track.artworkFileName != nil,
                downloadEndpoint: nil,
                artworkEndpoint: nil,
                error: nil,
                createdAt: job.createdAt,
                updatedAt: Date().timeIntervalSince1970
            )
            upsertJob(completed)
            HapticEngine.shared.downloadComplete()
        } catch {
            let failed = ResolveJobDTO(
                id: job.id,
                rawInput: job.rawInput,
                platform: job.platform,
                mode: job.mode,
                autoDownload: job.autoDownload,
                preferLossless: job.preferLossless,
                status: "failed",
                progress: 1.0,
                message: "Download failed",
                identity: job.identity,
                candidates: job.candidates,
                selectedCandidateID: candidate.id,
                fileName: nil,
                formatExt: nil,
                isLossless: false,
                isTrueLossless: false,
                sampleRateHz: nil,
                bitDepth: nil,
                sizeBytes: nil,
                durationSec: nil,
                provenance: nil,
                hasFile: false,
                hasArtwork: false,
                downloadEndpoint: nil,
                artworkEndpoint: nil,
                error: error.localizedDescription,
                createdAt: job.createdAt,
                updatedAt: Date().timeIntervalSince1970
            )
            upsertJob(failed)
            lastBannerError = error.localizedDescription
            HapticEngine.shared.error()
        }
    }

    public func syncCompletedServerTrackToDevice(_ job: ResolveJobDTO) async {
        await ingestCompletedJob(job)
    }

    public func processPendingShareQueue() async {
        // 1. Ingest any audio files shared directly from Telegram / Files / Safari
        let pendingAudioFiles = SharedAppGroupStore.shared.drainPendingAudioFileNames()
        if !pendingAudioFiles.isEmpty, let inboxDir = CadenceShared.sharedAudioInboxDirectory {
            for fileName in pendingAudioFiles {
                let srcURL = inboxDir.appendingPathComponent(fileName)
                guard FileManager.default.fileExists(atPath: srcURL.path) else { continue }
                do {
                    _ = try await LibraryStore.shared.ingestDownloadedTrack(
                        audioFileURL: srcURL,
                        suggestedFileName: fileName,
                        titleOverride: nil,
                        artistOverride: nil,
                        albumOverride: nil,
                        artworkData: nil,
                        provenance: "Shared Audio File",
                        sourceURL: nil,
                        isTrueLossless: true
                    )
                    HapticEngine.shared.downloadComplete()
                } catch {
                    try? FileManager.default.removeItem(at: srcURL)
                }
            }
        }

        // 2. Process any shared URLs / song queries
        let pending = SharedAppGroupStore.shared.drainPendingShares()
        guard !pending.isEmpty else { return }
        for item in pending {
            if SharedAppGroupStore.shared.useCompanionServer,
               let serverJobID = item.jobIDOnServer, !serverJobID.isEmpty,
               let job = try? await CompanionClient.shared.getJob(serverJobID) {
                upsertJob(job)
                if job.status == "completed" {
                    await ingestCompletedJob(job)
                } else if !job.isTerminal {
                    startPolling(jobID: job.id)
                }
                continue
            }

            _ = await submitInput(
                item.rawInput,
                mode: item.mode,
                autoDownload: SharedAppGroupStore.shared.autoDownloadSharedLinks,
                hintTitle: item.hintTitle,
                hintArtist: item.hintArtist
            )
        }
    }

    public func deleteJob(_ job: ResolveJobDTO) async {
        pollingTasks[job.id]?.cancel()
        pollingTasks[job.id] = nil
        activeJobs.removeAll { $0.id == job.id }
        if !job.id.hasPrefix("local-") && SharedAppGroupStore.shared.useCompanionServer {
            try? await CompanionClient.shared.deleteJob(job.id)
        }
    }

    // MARK: - Local & Companion Source Management

    public func toggleLocalSource(_ source: LocalSourceEntry, enabled: Bool) {
        var list = SharedAppGroupStore.shared.loadLocalSources()
        if let idx = list.firstIndex(where: { $0.id == source.id }) {
            list[idx].enabled = enabled
            SharedAppGroupStore.shared.saveLocalSources(list)
            localSources = list
            HapticEngine.shared.tabSwitch()
        }
    }

    public func addLocalSource(
        name: String,
        kind: FreeSourceKind,
        baseURL: String,
        apiKey: String = "",
        username: String = "",
        password: String = ""
    ) {
        var list = SharedAppGroupStore.shared.loadLocalSources()
        list.append(
            LocalSourceEntry(
                name: name,
                kind: kind.rawValue,
                enabled: true,
                baseURL: baseURL,
                apiKey: apiKey,
                username: username,
                password: password
            )
        )
        SharedAppGroupStore.shared.saveLocalSources(list)
        localSources = list
        HapticEngine.shared.downloadComplete()
    }

    public func deleteLocalSource(_ source: LocalSourceEntry) {
        var list = SharedAppGroupStore.shared.loadLocalSources()
        list.removeAll { $0.id == source.id }
        SharedAppGroupStore.shared.saveLocalSources(list)
        localSources = list
        HapticEngine.shared.tabSwitch()
    }

    public func toggleSource(_ source: FreeSource, enabled: Bool) async {
        do {
            let updated = try await CompanionClient.shared.setSourceEnabled(id: source.id, enabled: enabled)
            if let idx = serverSources.firstIndex(where: { $0.id == source.id }) {
                serverSources[idx] = updated
            }
            HapticEngine.shared.tabSwitch()
        } catch {
            lastBannerError = error.localizedDescription
            HapticEngine.shared.error()
        }
    }

    public func addSource(
        name: String,
        kind: FreeSourceKind,
        baseURL: String,
        apiKey: String = "",
        username: String = "",
        password: String = ""
    ) async -> Bool {
        if !SharedAppGroupStore.shared.useCompanionServer {
            addLocalSource(name: name, kind: kind, baseURL: baseURL, apiKey: apiKey, username: username, password: password)
            return true
        }
        do {
            let created = try await CompanionClient.shared.addSource(
                name: name,
                kind: kind,
                baseURL: baseURL,
                apiKey: apiKey,
                username: username,
                password: password
            )
            serverSources.append(created)
            HapticEngine.shared.downloadComplete()
            return true
        } catch {
            lastBannerError = error.localizedDescription
            HapticEngine.shared.error()
            return false
        }
    }

    public func deleteSource(_ source: FreeSource) async {
        do {
            try await CompanionClient.shared.deleteSource(id: source.id)
            serverSources.removeAll { $0.id == source.id }
            HapticEngine.shared.tabSwitch()
        } catch {
            lastBannerError = error.localizedDescription
        }
    }

    private func startPolling(jobID: String) {
        pollingTasks[jobID]?.cancel()
        pollingTasks[jobID] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !Task.isCancelled, let self else { return }
                do {
                    let latest = try await CompanionClient.shared.getJob(jobID)
                    self.upsertJob(latest)
                    if latest.status == "completed" {
                        await self.ingestCompletedJob(latest)
                        self.pollingTasks[jobID] = nil
                        return
                    }
                    if latest.status == "failed" {
                        HapticEngine.shared.error()
                        self.pollingTasks[jobID] = nil
                        return
                    }
                    if latest.status == "awaiting_selection" {
                        self.pollingTasks[jobID] = nil
                        return
                    }
                } catch {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    private func ingestCompletedJob(_ job: ResolveJobDTO) async {
        guard job.hasFile, !ingestedJobIDs.contains(job.id) else { return }
        ingestedJobIDs.insert(job.id)
        do {
            let (audioTemp, artData) = try await CompanionClient.shared.downloadAudioAndArtwork(for: job)
            let fileName = job.fileName ?? "track_\(job.id).\(job.formatExt ?? "flac")"
            _ = try await LibraryStore.shared.ingestDownloadedTrack(
                audioFileURL: audioTemp,
                suggestedFileName: fileName,
                titleOverride: job.identity?.title,
                artistOverride: job.identity?.artist,
                albumOverride: job.identity?.album,
                artworkData: artData,
                provenance: job.provenance ?? "Companion Source",
                sourceURL: job.rawInput,
                isTrueLossless: job.isTrueLossless,
                sampleRateOverride: job.sampleRateHz,
                bitDepthOverride: job.bitDepth
            )
            HapticEngine.shared.downloadComplete()
        } catch {
            ingestedJobIDs.remove(job.id)
            lastBannerError = "Import error: \(error.localizedDescription)"
            HapticEngine.shared.error()
        }
    }

    private func upsertJob(_ job: ResolveJobDTO) {
        if let idx = activeJobs.firstIndex(where: { $0.id == job.id }) {
            activeJobs[idx] = job
        } else {
            activeJobs.insert(job, at: 0)
        }
    }
}
