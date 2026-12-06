import SwiftUI
import UIKit

public struct ResolverInboxView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerService

    @State private var inputText: String = ""
    @State private var selectedMode: ResolveModeOption = .smart
    @State private var autoDownload: Bool = SharedAppGroupStore.shared.autoDownloadSharedLinks
    @State private var copiedBanner: Bool = false

    public enum ResolveModeOption: String, CaseIterable, Identifiable {
        case smart = "smart"
        case videoAudio = "video_audio"
        case identifyOnly = "identify_only"

        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .smart: return "Smart FLAC"
            case .videoAudio: return "Video Audio"
            case .identifyOnly: return "Identify"
            }
        }
    }

    public init() {}

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                headerBar

                // Template 5 stacked slim glass input capsule
                pasteInputBar

                // Mode selector pills
                HStack(spacing: 8) {
                    ForEach(ResolveModeOption.allCases) { opt in
                        let active = selectedMode == opt
                        Button {
                            HapticEngine.shared.tabSwitch()
                            selectedMode = opt
                        } label: {
                            Text(opt.label)
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(active ? .white : .white.opacity(0.62))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(active ? CadenceTheme.copperEclipse.opacity(0.45) : Color.white.opacity(0.06))
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(active ? CadenceTheme.copperEclipse.opacity(0.85) : Color.white.opacity(0.14), lineWidth: 0.85)
                                )
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)

                if let bannerError = downloads.lastBannerError {
                    SmokedGlassCard(cornerRadius: 18, tintColor: CadenceTheme.emberGlow) {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(CadenceTheme.emberGlow)
                            Text(bannerError)
                                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.88))
                            Spacer()
                        }
                        .padding(12)
                    }
                    .padding(.horizontal, 20)
                }

                // Hero Nocturnal Eclipse Card (Template 4)
                heroEclipseCard

                // Template 5 two-column split glass tiles
                splitStatusTiles

                // Jobs & Candidates Stack
                if !downloads.activeJobs.isEmpty {
                    jobsSection
                }

                Color.clear.frame(height: player.currentTrack != nil ? 168 : 104)
            }
            .padding(.top, 8)
        }
        .onAppear {
            if !appState.prefilledResolveInput.isEmpty {
                inputText = appState.prefilledResolveInput
                appState.prefilledResolveInput = ""
            }
        }
        .refreshable {
            await downloads.refreshAll()
        }
    }

    private var headerBar: some View {
        HStack {
            LiquidGlassCircleButton(systemName: "arrow.clockwise") {
                Task { await downloads.refreshAll() }
            }
            Spacer()
            Text("Smart Inbox")
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Spacer()
            LiquidGlassCircleButton(systemName: "doc.on.clipboard") {
                if let clip = UIPasteboard.general.string, !clip.isEmpty {
                    inputText = clip
                    submitCurrentInput()
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var pasteInputBar: some View {
        SmokedGlassCard(cornerRadius: 24) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))

                TextField("Paste YouTube, Instagram, Spotify, or song...", text: $inputText)
                    .font(.system(size: 14.5, design: .rounded))
                    .foregroundStyle(.white)
                    .tint(CadenceTheme.copperEclipse)
                    .submitLabel(.go)
                    .onSubmit { submitCurrentInput() }

                if !inputText.isEmpty {
                    Button {
                        submitCurrentInput()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(CadenceTheme.copperEclipse)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .padding(.horizontal, 20)
    }

    private var heroEclipseCard: some View {
        let latest = downloads.activeJobs.first

        return ZStack {
            EclipseHorizonBackdrop(accent: CadenceTheme.copperEclipse)

            if let job = latest {
                VStack(spacing: 12) {
                    Text(statusEyebrow(for: job))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .tracking(1.1)
                        .foregroundStyle(CadenceTheme.copperEclipse)

                    Text(job.identity.map { "\($0.title)" } ?? job.rawInput)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    if let artist = job.identity?.artist, !artist.isEmpty {
                        Text(artist)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                    }

                    if !job.isTerminal && job.status != "awaiting_selection" {
                        ProgressView(value: job.progress)
                            .tint(CadenceTheme.copperEclipse)
                            .padding(.horizontal, 36)
                    }

                    Text(job.message)
                        .font(.system(size: 12.5, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(0.62))
                        .multilineTextAlignment(.center)

                    if let ident = job.identity, !ident.title.isEmpty {
                        let queryStr = ident.artist.isEmpty ? ident.title : "\(ident.artist) - \(ident.title)"
                        Button {
                            UIPasteboard.general.string = queryStr
                            HapticEngine.shared.rigidConfirm()
                            copiedBanner = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_800_000_000)
                                copiedBanner = false
                            }
                        } label: {
                            Label(copiedBanner ? "Copied Song Name" : "Copy Song Name", systemImage: copiedBanner ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.12), in: Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.75))
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                }
                .padding(22)
            } else {
                VStack(spacing: 14) {
                    Text("smart resolution")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))

                    Image(systemName: "eye")
                        .font(.system(size: 32, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.82))

                    Text("share any link from instagram, youtube,\nspotify or paste a song title to match\nhigh-res flac from your free sources")
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                .padding(24)
            }
        }
        .frame(height: 196)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(CadenceTheme.specularGlassStroke, lineWidth: 0.9)
        )
        .padding(.horizontal, 20)
    }

    private var splitStatusTiles: some View {
        HStack(spacing: 12) {
            Button {
                autoDownload.toggle()
                SharedAppGroupStore.shared.autoDownloadSharedLinks = autoDownload
                HapticEngine.shared.tabSwitch()
            } label: {
                SmokedGlassCard(cornerRadius: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "sparkles")
                                .font(.system(size: 18, weight: .light))
                                .foregroundStyle(autoDownload ? CadenceTheme.copperEclipse : .white.opacity(0.5))
                            Spacer()
                            Text(autoDownload ? "ON" : "MANUAL")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(autoDownload ? CadenceTheme.copperEclipse : .white.opacity(0.5))
                        }
                        Spacer()
                        Text("Auto-FLAC")
                            .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(autoDownload ? "Downloads best lossless match" : "Let me pick source")
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(2)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 116, maxHeight: 116, alignment: .leading)
                }
            }
            .buttonStyle(LiquidPressStyle())

            SmokedGlassCard(cornerRadius: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Queue")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                    Text("\(downloads.activeJobs.count)")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(downloads.isCompanionEnabled
                         ? (downloads.serverHealth != nil ? "Companion online" : "Companion offline")
                         : "On-device active")
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(
                            (!downloads.isCompanionEnabled || downloads.serverHealth != nil)
                                ? Color(hex: "#6EF2B6")
                                : CadenceTheme.emberGlow
                        )
                        .lineLimit(1)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 116, maxHeight: 116, alignment: .leading)
            }
        }
        .padding(.horizontal, 20)
    }

    private var jobsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Activity")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)

            ForEach(downloads.activeJobs) { job in
                jobCard(job)
                    .padding(.horizontal, 20)
            }
        }
    }

    private func jobCard(_ job: ResolveJobDTO) -> some View {
        SmokedGlassCard(cornerRadius: 22) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: platformIcon(job.platform))
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(CadenceTheme.copperEclipse)
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.06), in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.identity?.title ?? job.rawInput)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if let artist = job.identity?.artist, !artist.isEmpty {
                                Text(artist)
                                    .lineLimit(1)
                            }
                            Text("·")
                            Text(job.status.replacingOccurrences(of: "_", with: " ").capitalized)
                        }
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                    }

                    Spacer()

                    if job.status == "completed", let fmt = job.formatExt {
                        Button {
                            if let existing = library.tracks.first(where: { $0.sourceURL == job.rawInput || $0.title == job.identity?.title }) {
                                player.play(track: existing, in: library.tracks)
                            } else {
                                Task { await downloads.syncCompletedServerTrackToDevice(job) }
                            }
                        } label: {
                            Text(fmt.uppercased())
                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(CadenceTheme.copperEclipse.opacity(0.65), in: Capsule())
                        }
                    } else {
                        Button {
                            Task { await downloads.deleteJob(job) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(6)
                        }
                    }
                }

                if let error = job.error {
                    Text(error)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(CadenceTheme.emberGlow)
                }

                if !job.candidates.isEmpty && (job.status == "awaiting_selection" || job.status == "failed") {
                    Divider().overlay(Color.white.opacity(0.08))
                    VStack(spacing: 8) {
                        ForEach(job.candidates.prefix(4)) { cand in
                            candidateRow(jobID: job.id, candidate: cand)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private func candidateRow(jobID: String, candidate: SourceCandidateDTO) -> some View {
        Button {
            Task { await downloads.selectCandidate(jobID: jobID, candidateID: candidate.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: candidate.isLossless ? "waveform" : "music.note")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(candidate.isLossless ? Color(hex: "#8FE3FF") : .white.opacity(0.65))

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(candidate.sourceName) · \(candidate.qualityLabel)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(candidate.artist) — \(candidate.title) · \(Int(candidate.matchScore * 100))% match")
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(CadenceTheme.copperEclipse)
            }
            .padding(10)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle())
    }

    private func submitCurrentInput() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        inputText = ""
        Task {
            _ = await downloads.submitInput(text, mode: selectedMode.rawValue)
        }
    }

    private func statusEyebrow(for job: ResolveJobDTO) -> String {
        let conf = Int(((job.identity?.confidence ?? 0) * 100).rounded())
        if job.status == "completed" {
            return "READY · \(job.formatExt?.uppercased() ?? "AUDIO")"
        }
        if conf > 0 {
            return "\(job.platform.replacingOccurrences(of: "_", with: " ").uppercased()) · \(conf)% MATCH"
        }
        return job.platform.uppercased()
    }

    private func platformIcon(_ platform: String) -> String {
        switch platform {
        case "youtube": return "play.rectangle"
        case "instagram": return "camera.aperture"
        case "spotify": return "dot.radiowaves.left.and.right"
        case "apple_music": return "music.note"
        default: return "waveform"
        }
    }
}
