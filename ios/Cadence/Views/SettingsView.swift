import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayerService

    @State private var useCompanion: Bool = SharedAppGroupStore.shared.useCompanionServer
    @State private var serverURL: String = SharedAppGroupStore.shared.serverBaseURL
    @State private var apiToken: String = SharedAppGroupStore.shared.apiToken
    @State private var preferLossless: Bool = SharedAppGroupStore.shared.preferLossless
    @State private var autoDownload: Bool = SharedAppGroupStore.shared.autoDownloadSharedLinks
    @State private var hapticsEnabled: Bool = HapticEngine.shared.isEnabled
    @State private var hapticStrength: Double = Double(HapticEngine.shared.intensityScale)
    @State private var connectionMessage: String?

    public init() {}

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                HStack {
                    Text("Settings")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                // Audio & Importing Overview
                SmokedGlassCard(cornerRadius: 24) {
                    VStack(spacing: 14) {
                        Toggle(isOn: $preferLossless) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Prefer True Lossless FLAC")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("Rank native 24-bit/16-bit FLAC highest")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .tint(CadenceTheme.plumGlow)
                        .onChange(of: preferLossless) { _, v in
                            SharedAppGroupStore.shared.preferLossless = v
                            HapticEngine.shared.tabSwitch()
                        }

                        Divider().overlay(Color.white.opacity(0.08))

                        Toggle(isOn: $autoDownload) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Auto-Download Matched Links")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("Automatically fetch strong matches from Free Sources")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .tint(CadenceTheme.plumGlow)
                        .onChange(of: autoDownload) { _, v in
                            SharedAppGroupStore.shared.autoDownloadSharedLinks = v
                            HapticEngine.shared.tabSwitch()
                        }
                    }
                    .padding(16)
                }
                .padding(.horizontal, 20)

                // Haptics & Tactile Engine
                SmokedGlassCard(cornerRadius: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle(isOn: $hapticsEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("CoreHaptics Tactile Engine")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("Dial ticks, heartbeat favorites, spring playback taps")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .tint(CadenceTheme.emberGlow)
                        .onChange(of: hapticsEnabled) { _, v in
                            HapticEngine.shared.isEnabled = v
                            if v { HapticEngine.shared.playToggle(isPlaying: true) }
                        }

                        if hapticsEnabled {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Haptic Strength")
                                        .font(.system(size: 13, weight: .medium, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.7))
                                    Spacer()
                                    Text("\(Int(hapticStrength * 100))%")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                                Slider(value: $hapticStrength, in: 0.25...1.0, step: 0.05)
                                    .tint(CadenceTheme.emberGlow)
                                    .onChange(of: hapticStrength) { _, v in
                                        HapticEngine.shared.intensityScale = Float(v)
                                        HapticEngine.shared.scrubTick()
                                    }
                            }
                        }
                    }
                    .padding(16)
                }
                .padding(.horizontal, 20)

                // Optional Companion Server
                SmokedGlassCard(cornerRadius: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $useCompanion) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Optional Companion Server")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("Off by default — runs 100% on-device. Turn on only if you self-host companion-server.")
                                    .font(.system(size: 11.5, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .tint(CadenceTheme.sapphireGlow)
                        .onChange(of: useCompanion) { _, v in
                            SharedAppGroupStore.shared.useCompanionServer = v
                            HapticEngine.shared.tabSwitch()
                            Task { await downloads.refreshAll() }
                        }

                        if useCompanion {
                            TextField("http://192.168.1.10:8742 or Tailscale URL", text: $serverURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 14, design: .monospaced))
                                .padding(12)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                            SecureField("Optional Bearer API Token", text: $apiToken)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 14, design: .monospaced))
                                .padding(12)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                            HStack {
                                Button {
                                    saveAndTestConnection()
                                } label: {
                                    Text("Save & Test")
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 10)
                                        .background(CadenceTheme.sapphireGlow.opacity(0.8), in: Capsule())
                                }
                                .buttonStyle(LiquidPressStyle())

                                if let connectionMessage {
                                    Text(connectionMessage)
                                        .font(.system(size: 12, weight: .medium, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .padding(.horizontal, 20)

                // Storage Summary
                SmokedGlassCard(cornerRadius: 24) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("On-Device Storage")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("\(library.tracks.count) tracks · \(library.losslessCount) lossless")
                                .font(.system(size: 12.5, design: .rounded))
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: library.totalStorageBytes, countStyle: .file))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .padding(16)
                }
                .padding(.horizontal, 20)

                Color.clear.frame(height: player.currentTrack != nil ? 168 : 104)
            }
        }
    }

    private func saveAndTestConnection() {
        SharedAppGroupStore.shared.serverBaseURL = serverURL
        SharedAppGroupStore.shared.apiToken = apiToken
        connectionMessage = "Testing..."
        Task {
            await downloads.refreshAll()
            if let health = downloads.serverHealth {
                connectionMessage = "Connected (v\(health.version))"
                HapticEngine.shared.downloadComplete()
            } else {
                connectionMessage = downloads.lastBannerError ?? "Connection failed"
                HapticEngine.shared.error()
            }
        }
    }
}
