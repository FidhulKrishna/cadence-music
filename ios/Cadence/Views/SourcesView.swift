import SwiftUI

public struct SourcesView: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var player: AudioPlayerService

    @State private var showingAddSource: Bool = false

    public init() {}

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                headerBar

                // Mode & Connection Banner (Template 5 top pill)
                SmokedGlassCard(cornerRadius: 22) {
                    HStack(spacing: 12) {
                        let isHealthy = !downloads.isCompanionEnabled || downloads.serverHealth != nil
                        Circle()
                            .fill(isHealthy ? Color(hex: "#6EF2B6") : CadenceTheme.emberGlow)
                            .frame(width: 9, height: 9)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(downloads.isCompanionEnabled
                                 ? (downloads.serverHealth != nil ? "Companion Server Connected" : "Companion Server Unreachable")
                                 : "On-Device Sources Active")
                                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(downloads.isCompanionEnabled
                                 ? SharedAppGroupStore.shared.serverBaseURL
                                 : "Searches directly from your iPhone — no server required")
                                .font(.system(size: 11.5, design: .rounded))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }

                        Spacer()

                        if downloads.isCompanionEnabled, let caps = downloads.serverHealth?.capabilities {
                            HStack(spacing: 5) {
                                if caps["yt_dlp"] == true { capBadge("yt-dlp") }
                                if caps["ffmpeg"] == true { capBadge("ffmpeg") }
                            }
                        }
                    }
                    .padding(14)
                }
                .padding(.horizontal, 20)

                if downloads.isCompanionEnabled && !downloads.serverSources.isEmpty {
                    VStack(spacing: 12) {
                        ForEach(downloads.serverSources) { source in
                            serverSourceCard(source)
                        }
                    }
                    .padding(.horizontal, 20)
                } else {
                    VStack(spacing: 12) {
                        ForEach(downloads.localSources) { source in
                            localSourceCard(source)
                        }
                    }
                    .padding(.horizontal, 20)
                }

                Color.clear.frame(height: player.currentTrack != nil ? 168 : 104)
            }
            .padding(.top, 8)
        }
        .sheet(isPresented: $showingAddSource) {
            AddSourceSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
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
            Text("Free Sources")
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Spacer()
            LiquidGlassCircleButton(systemName: "plus") {
                showingAddSource = true
            }
        }
        .padding(.horizontal, 20)
    }

    private func capBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.1), in: Capsule())
    }

    private func localSourceCard(_ source: LocalSourceEntry) -> some View {
        let parsedKind = FreeSourceKind(rawValue: source.kind) ?? .customJSON
        return SmokedGlassCard(cornerRadius: 22) {
            HStack(spacing: 12) {
                Image(systemName: parsedKind.symbolName)
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(source.enabled ? Color(hex: "#8BB3FF") : .white.opacity(0.4))
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(source.name)
                        .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(source.baseURL.isEmpty ? parsedKind.displayName : source.baseURL)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { source.enabled },
                    set: { newVal in
                        downloads.toggleLocalSource(source, enabled: newVal)
                    }
                ))
                .labelsHidden()
                .tint(CadenceTheme.sapphireGlow)
            }
            .padding(14)
        }
        .contextMenu {
            if parsedKind == .customJSON || parsedKind == .subsonic {
                Button(role: .destructive) {
                    downloads.deleteLocalSource(source)
                } label: {
                    Label("Remove Source", systemImage: "trash")
                }
            }
        }
    }

    private func serverSourceCard(_ source: FreeSource) -> some View {
        SmokedGlassCard(cornerRadius: 22) {
            HStack(spacing: 12) {
                Image(systemName: source.parsedKind.symbolName)
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(source.enabled ? Color(hex: "#8BB3FF") : .white.opacity(0.4))
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(source.name)
                        .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(source.extra?["description"] ?? (source.baseURL.isEmpty ? source.parsedKind.displayName : source.baseURL))
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(2)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { source.enabled },
                    set: { newVal in
                        Task { await downloads.toggleSource(source, enabled: newVal) }
                    }
                ))
                .labelsHidden()
                .tint(CadenceTheme.sapphireGlow)
            }
            .padding(14)
        }
        .contextMenu {
            if source.parsedKind == .customJSON || source.parsedKind == .subsonic {
                Button(role: .destructive) {
                    Task { await downloads.deleteSource(source) }
                } label: {
                    Label("Remove Source", systemImage: "trash")
                }
            }
        }
    }
}

private struct AddSourceSheet: View {
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var kind: FreeSourceKind = .customJSON
    @State private var baseURL: String = ""
    @State private var apiKey: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var isSaving: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                CadenceTheme.oledBlack.ignoresSafeArea()

                Form {
                    Section("Source Details") {
                        TextField("Display Name (e.g. My FLAC Mirror)", text: $name)
                        Picker("Source Type", selection: $kind) {
                            ForEach([FreeSourceKind.customJSON, .subsonic, .jamendo, .internetArchive]) { k in
                                Text(k.displayName).tag(k)
                            }
                        }
                        TextField(kind == .subsonic ? "Server URL (https://navidrome.local)" : "Endpoint URL (supports {query}, {title}, {artist})", text: $baseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    if kind == .subsonic {
                        Section("Subsonic / Navidrome Credentials") {
                            TextField("Username", text: $username)
                                .textInputAutocapitalization(.never)
                            SecureField("Password", text: $password)
                        }
                    } else {
                        Section("Optional API Key / Client ID") {
                            SecureField("Bearer Token or Client ID", text: $apiKey)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Add Free Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving..." : "Add") {
                        isSaving = true
                        Task {
                            let ok = await downloads.addSource(
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                kind: kind,
                                baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                                apiKey: apiKey,
                                username: username,
                                password: password
                            )
                            isSaving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
        }
    }
}
