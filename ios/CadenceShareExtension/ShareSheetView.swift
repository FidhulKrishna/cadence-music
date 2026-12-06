import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShareSheetViewModel: ObservableObject {
    @Published var extractedInput: String = ""
    @Published var importedAudioNames: [String] = []
    @Published var mode: String = "smart"
    @Published var statusLabel: String = "Reading shared item..."
    @Published var identifiedTitle: String?
    @Published var identifiedArtist: String?
    @Published var qualityLabel: String?
    @Published var isBusy: Bool = false
    @Published var isDone: Bool = false
    @Published var isAudioImport: Bool = false
    @Published var errorMessage: String?

    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let notify = UINotificationFeedbackGenerator()

    func extractInput(from items: [Any]) async {
        impact.prepare()
        notify.prepare()

        var audioFilesCopied: [String] = []
        var collectedURL: String?
        var collectedText: String?

        for case let extItem as NSExtensionItem in items {
            for provider in extItem.attachments ?? [] {
                if let audioType = matchingAudioType(for: provider) {
                    if let savedName = await copyAudioItem(from: provider, typeIdentifier: audioType) {
                        audioFilesCopied.append(savedName)
                    }
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await loadURL(from: provider) {
                        if isAudioFileURL(url), let saved = copyLocalURLToInbox(url) {
                            audioFilesCopied.append(saved)
                        } else {
                            collectedURL = url.absoluteString
                        }
                    }
                }
                if collectedURL == nil && provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let text = try? await loadText(from: provider) {
                        collectedText = text
                    }
                }
            }
        }

        if !audioFilesCopied.isEmpty {
            isAudioImport = true
            importedAudioNames = audioFilesCopied
            for name in audioFilesCopied {
                SharedAppGroupStore.shared.appendPendingAudioFileName(name)
            }
            identifiedTitle = audioFilesCopied.count == 1
                ? audioFilesCopied[0].replacingOccurrences(of: "_", with: " ")
                : "\(audioFilesCopied.count) Audio Files"
            statusLabel = "Saved to Cadence Library! Open Cadence to play."
            isDone = true
            notify.notificationOccurred(.success)
            return
        }

        let resolved = (collectedURL ?? collectedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if resolved.isEmpty {
            statusLabel = "No link, song text, or audio file found"
            return
        }
        extractedInput = resolved
        impact.impactOccurred()
        await handleSharedLinkOrText(resolved)
    }

    func handleSharedLinkOrText(_ input: String) async {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isBusy = true
        errorMessage = nil

        // If Companion Server is explicitly enabled, try sending it there first
        if SharedAppGroupStore.shared.useCompanionServer,
           let jobResult = await submitToCompanionServer(trimmed) {
            SharedAppGroupStore.shared.appendPendingShare(
                PendingShareItem(
                    rawInput: trimmed,
                    hintTitle: jobResult.title,
                    hintArtist: jobResult.artist,
                    jobIDOnServer: jobResult.jobID,
                    mode: mode
                )
            )
            identifiedTitle = jobResult.title
            identifiedArtist = jobResult.artist
            statusLabel = "Queued on Companion Server"
            isBusy = false
            isDone = true
            notify.notificationOccurred(.success)
            return
        }

        // Otherwise resolve song name/artist completely on-device via public metadata!
        statusLabel = "Identifying song on-device..."
        let quickMeta = await quickIdentifyOnDevice(trimmed)
        identifiedTitle = quickMeta.title
        identifiedArtist = quickMeta.artist

        SharedAppGroupStore.shared.appendPendingShare(
            PendingShareItem(
                rawInput: trimmed,
                hintTitle: quickMeta.title,
                hintArtist: quickMeta.artist,
                jobIDOnServer: nil,
                mode: mode
            )
        )
        statusLabel = quickMeta.title != nil
            ? "Song identified — open Cadence Inbox to fetch FLAC"
            : "Saved to Cadence Inbox"
        isBusy = false
        isDone = true
        notify.notificationOccurred(.success)
    }

    private func submitToCompanionServer(_ input: String) async -> (jobID: String?, title: String?, artist: String?)? {
        let baseRaw = SharedAppGroupStore.shared.serverBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let baseURL = URL(string: baseRaw),
              let endpoint = URL(string: "/api/v1/resolve", relativeTo: baseURL) else {
            return nil
        }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = SharedAppGroupStore.shared.apiToken
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let body: [String: Any] = [
            "input": input,
            "auto_download": SharedAppGroupStore.shared.autoDownloadSharedLinks,
            "prefer_lossless": SharedAppGroupStore.shared.preferLossless,
            "mode": mode
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            let ident = obj["identity"] as? [String: Any]
            return (
                obj["id"] as? String,
                ident?["title"] as? String,
                ident?["artist"] as? String
            )
        } catch {
            return nil
        }
    }

    private func quickIdentifyOnDevice(_ input: String) async -> (title: String?, artist: String?) {
        let lower = input.lowercased()
        if lower.contains("spotify.com") || lower.contains("spotify:track:") {
            let encoded = input.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? input
            if let url = URL(string: "https://open.spotify.com/oembed?url=\(encoded)"),
               let (data, _) = try? await URLSession.shared.data(from: url),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let title = json["title"] as? String {
                return (title, nil)
            }
        } else if lower.contains("youtube.com") || lower.contains("youtu.be") {
            let encoded = input.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? input
            if let url = URL(string: "https://www.youtube.com/oembed?url=\(encoded)&format=json"),
               let (data, _) = try? await URLSession.shared.data(from: url),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawTitle = json["title"] as? String {
                let author = json["author_name"] as? String
                return (rawTitle, author)
            }
        }
        return (nil, nil)
    }

    private func matchingAudioType(for provider: NSItemProvider) -> String? {
        let audioCandidates = [
            "org.xiph.flac",
            "public.flac",
            UTType.audio.identifier,
            UTType.mp3.identifier,
            UTType.mpeg4Audio.identifier,
            UTType.wav.identifier,
            UTType.aiff.identifier
        ]
        for id in audioCandidates where provider.hasItemConformingToTypeIdentifier(id) {
            return id
        }
        return nil
    }

    private func isAudioFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ["flac", "alac", "m4a", "wav", "aiff", "aif", "mp3", "opus"].contains(ext)
    }

    private func copyAudioItem(from provider: NSItemProvider, typeIdentifier: String) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    cont.resume(returning: nil)
                    return
                }
                let saved = self.copyLocalURLToInbox(url)
                cont.resume(returning: saved)
            }
        }
    }

    private func copyLocalURLToInbox(_ srcURL: URL) -> String? {
        guard let inboxDir = CadenceShared.sharedAudioInboxDirectory else { return nil }
        let scoped = srcURL.startAccessingSecurityScopedResource()
        defer { if scoped { srcURL.stopAccessingSecurityScopedResource() } }

        let fileName = "\(UUID().uuidString.prefix(6))_\(srcURL.lastPathComponent)"
        let dest = inboxDir.appendingPathComponent(fileName)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: srcURL, to: dest)
            return fileName
        } catch {
            return nil
        }
    }

    private func loadURL(from provider: NSItemProvider) async throws -> URL? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, err in
                if let err {
                    cont.resume(throwing: err)
                } else if let url = item as? URL {
                    cont.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    cont.resume(returning: url)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async throws -> String? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume(returning: item as? String)
                }
            }
        }
    }
}

struct ShareSheetView: View {
    @ObservedObject var model: ShareSheetViewModel
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.02, blue: 0.03)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Capsule()
                    .fill(Color.white.opacity(0.3))
                    .frame(width: 38, height: 4.5)
                    .padding(.top, 10)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cadence")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(model.isAudioImport ? "Import Lossless Audio" : "Smart Song Capture")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button("Done", action: onDismiss)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }

                VStack(alignment: .leading, spacing: 10) {
                    if let title = model.identifiedTitle {
                        Text(title)
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        if let artist = model.identifiedArtist, !artist.isEmpty {
                            Text(artist)
                                .font(.system(size: 14, design: .rounded))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    } else {
                        Text(model.extractedInput.isEmpty ? "Waiting for shared item..." : model.extractedInput)
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(3)
                    }

                    HStack(spacing: 8) {
                        if model.isBusy {
                            ProgressView().tint(Color(red: 0.92, green: 0.42, blue: 0.21))
                        } else if model.isDone {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color(red: 0.43, green: 0.95, blue: 0.71))
                        }
                        Text(model.statusLabel)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.8))
                    }

                    if let err = model.errorMessage {
                        Text(err)
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.32))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.9)
                )

                if !model.isAudioImport && SharedAppGroupStore.shared.useCompanionServer {
                    HStack(spacing: 10) {
                        modeButton(title: "Smart FLAC", mode: "smart")
                        modeButton(title: "Video Audio", mode: "video_audio")
                    }
                }

                Spacer()
            }
            .padding(.horizontal, 20)
        }
        .preferredColorScheme(.dark)
    }

    private func modeButton(title: String, mode: String) -> some View {
        let active = model.mode == mode
        return Button {
            model.mode = mode
            Task { await model.handleSharedLinkOrText(model.extractedInput) }
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    Capsule()
                        .fill(active ? Color(red: 0.78, green: 0.28, blue: 0.62).opacity(0.65) : Color.white.opacity(0.08))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(active ? 0.45 : 0.16), lineWidth: 0.9)
                )
        }
    }
}
