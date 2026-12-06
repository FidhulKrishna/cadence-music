import AVFoundation
import ActivityKit
import Combine
import Foundation
import MediaPlayer
import UIKit

public enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off, all, one

    public var symbolName: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

@MainActor
public final class AudioPlayerService: NSObject, ObservableObject, AVAudioPlayerDelegate {
    public static let shared = AudioPlayerService()

    @Published public private(set) var currentTrack: Track?
    @Published public private(set) var queue: [Track] = []
    @Published public private(set) var currentIndex: Int = 0
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var spectrumLevels: [Double] = Array(repeating: 0.12, count: 16)
    @Published public private(set) var normalizedEnergy: Double = 0
    @Published public var isShuffled: Bool = false
    @Published public var repeatMode: RepeatMode = .off

    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    private var liveActivity: Activity<CadencePlaybackAttributes>?
    private var lastLiveActivityUpdate: Date = .distantPast
    private var smoothedBands: [Double] = Array(repeating: 0.12, count: 16)
    private var unshuffledQueue: [Track] = []
    private var artworkProvider: ((Track) -> URL?)?
    private var playCountRecorder: ((UUID) -> Void)?

    private override init() {
        super.init()
        configureAudioSession()
        configureRemoteCommands()
        registerDarwinObservers()
    }

    public func configure(
        trackURLResolver: @escaping (Track) -> URL,
        artworkURLResolver: @escaping (Track) -> URL?,
        onTrackPlayed: @escaping (UUID) -> Void
    ) {
        self.trackURLResolver = trackURLResolver
        self.artworkProvider = artworkURLResolver
        self.playCountRecorder = onTrackPlayed
    }

    private var trackURLResolver: ((Track) -> URL)?

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Best-effort audio session activation
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == .began {
                    self.pause()
                } else if type == .ended {
                    let optsVal = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    if AVAudioSession.InterruptionOptions(rawValue: optsVal).contains(.shouldResume) {
                        self.resume()
                    }
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal) else { return }
            if reason == .oldDeviceUnavailable {
                Task { @MainActor [weak self] in
                    self?.pause()
                }
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func registerDarwinObservers() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        let register: (String, CFNotificationCallback) -> Void = { name, callback in
            CFNotificationCenterAddObserver(
                center,
                observer,
                callback,
                name as CFString,
                nil,
                .deliverImmediately
            )
        }

        register(CadenceShared.DarwinNotification.togglePlayback) { _, obs, _, _, _ in
            guard let obs else { return }
            let service = Unmanaged<AudioPlayerService>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in service.togglePlayPause() }
        }
        register(CadenceShared.DarwinNotification.nextTrack) { _, obs, _, _, _ in
            guard let obs else { return }
            let service = Unmanaged<AudioPlayerService>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in service.next() }
        }
        register(CadenceShared.DarwinNotification.previousTrack) { _, obs, _, _, _ in
            guard let obs else { return }
            let service = Unmanaged<AudioPlayerService>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in service.previous() }
        }
    }

    public func play(track: Track, in queueTracks: [Track]) {
        unshuffledQueue = queueTracks
        if isShuffled {
            var remaining = queueTracks.filter { $0.id != track.id }
            remaining.shuffle()
            queue = [track] + remaining
            currentIndex = 0
        } else {
            queue = queueTracks
            currentIndex = queueTracks.firstIndex(where: { $0.id == track.id }) ?? 0
        }
        loadAndPlayCurrent()
    }

    public func toggleShuffle() {
        isShuffled.toggle()
        HapticEngine.shared.tabSwitch()
        guard let currentTrack else { return }
        if isShuffled {
            if unshuffledQueue.isEmpty { unshuffledQueue = queue }
            var rest = unshuffledQueue.filter { $0.id != currentTrack.id }
            rest.shuffle()
            queue = [currentTrack] + rest
            currentIndex = 0
        } else if !unshuffledQueue.isEmpty {
            queue = unshuffledQueue
            currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) ?? 0
        }
    }

    public func cycleRepeatMode() {
        HapticEngine.shared.tabSwitch()
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else if player != nil {
            resume()
        } else if !queue.isEmpty {
            loadAndPlayCurrent()
        }
    }

    public func pause() {
        player?.pause()
        isPlaying = false
        HapticEngine.shared.playToggle(isPlaying: false)
        stopMeterTimer()
        smoothedBands = Array(repeating: 0.12, count: 16)
        spectrumLevels = smoothedBands
        normalizedEnergy = 0
        updateNowPlayingInfo()
        updateLiveActivity(force: true)
    }

    public func resume() {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        HapticEngine.shared.playToggle(isPlaying: true)
        startMeterTimer()
        updateNowPlayingInfo()
        updateLiveActivity(force: true)
    }

    public func seek(to seconds: Double) {
        guard let player else { return }
        let clamped = min(max(seconds, 0), max(player.duration, 0))
        player.currentTime = clamped
        currentTime = clamped
        updateNowPlayingInfo()
        updateLiveActivity(force: true)
    }

    public func next() {
        guard !queue.isEmpty else { return }
        HapticEngine.shared.trackChange()
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            loadAndPlayCurrent()
        } else if repeatMode == .all {
            currentIndex = 0
            loadAndPlayCurrent()
        } else {
            pause()
            seek(to: 0)
        }
    }

    public func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3.0 {
            HapticEngine.shared.cardTap()
            seek(to: 0)
            return
        }
        HapticEngine.shared.trackChange()
        if currentIndex > 0 {
            currentIndex -= 1
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
        }
        loadAndPlayCurrent()
    }

    private func loadAndPlayCurrent() {
        guard queue.indices.contains(currentIndex) else { return }
        let track = queue[currentIndex]
        guard let url = trackURLResolver?(track) else { return }

        stopMeterTimer()
        player?.stop()

        do {
            try AVAudioSession.sharedInstance().setActive(true)
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.isMeteringEnabled = true
            audioPlayer.prepareToPlay()
            audioPlayer.play()

            player = audioPlayer
            currentTrack = track
            duration = audioPlayer.duration > 0 ? audioPlayer.duration : track.durationSeconds
            currentTime = 0
            isPlaying = true
            playCountRecorder?(track.id)

            HapticEngine.shared.playToggle(isPlaying: true)
            startMeterTimer()
            updateNowPlayingInfo()
            startOrUpdateLiveActivity()
        } catch {
            HapticEngine.shared.error()
            isPlaying = false
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.repeatMode == .one {
                self.seek(to: 0)
                self.resume()
            } else {
                self.next()
            }
        }
    }

    private func startMeterTimer() {
        stopMeterTimer()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickMeters()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func tickMeters() {
        guard let player else { return }
        currentTime = player.currentTime
        if duration <= 0, player.duration > 0 {
            duration = player.duration
        }
        player.updateMeters()

        let ch0 = normalizePower(player.averagePower(forChannel: 0))
        let ch1 = player.numberOfChannels > 1 ? normalizePower(player.averagePower(forChannel: 1)) : ch0
        let peak = normalizePower(player.peakPower(forChannel: 0))
        let energy = (ch0 + ch1 + peak) / 3.0
        normalizedEnergy = energy

        let phase = player.currentTime * 4.2
        var nextBands: [Double] = []
        nextBands.reserveCapacity(16)
        for idx in 0..<16 {
            let centerBias = 1.0 - abs(Double(idx) - 7.5) / 9.5
            let harmonic = 0.5 + 0.5 * sin(phase + Double(idx) * 0.65)
            let channelMix = idx % 2 == 0 ? ch0 : ch1
            let target = min(1.0, max(0.08, 0.14 + (channelMix * 0.62 + peak * 0.28) * (0.45 + 0.55 * harmonic) * (0.65 + 0.35 * centerBias)))
            let prev = smoothedBands[idx]
            let smoothed = prev * 0.68 + target * 0.32
            nextBands.append(smoothed)
        }
        smoothedBands = nextBands
        spectrumLevels = nextBands

        if Date().timeIntervalSince(lastLiveActivityUpdate) >= 5.0 {
            updateLiveActivity(force: false)
        }
    }

    private func normalizePower(_ decibels: Float) -> Double {
        if decibels < -60 { return 0.0 }
        let linear = pow(10.0, Double(decibels) / 20.0)
        return min(max(linear * 1.6, 0.0), 1.0)
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let artURL = artworkProvider?(track),
           let image = UIImage(contentsOfFile: artURL.path) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func prepareLiveActivityArtwork(for track: Track) -> String? {
        guard let sourceURL = artworkProvider?(track),
              let dir = CadenceShared.liveActivityArtworkDirectory,
              let uiImage = UIImage(contentsOfFile: sourceURL.path) else {
            return nil
        }
        let targetName = "thumb_\(track.id.uuidString).jpg"
        let targetURL = dir.appendingPathComponent(targetName)
        if !FileManager.default.fileExists(atPath: targetURL.path) {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 140, height: 140))
            let resized = renderer.image { _ in
                uiImage.draw(in: CGRect(x: 0, y: 0, width: 140, height: 140))
            }
            if let jpeg = resized.jpegData(compressionQuality: 0.78) {
                try? jpeg.write(to: targetURL)
            }
        }
        return targetName
    }

    private func startOrUpdateLiveActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let track = currentTrack else { return }
        let thumbName = prepareLiveActivityArtwork(for: track)
        let state = CadencePlaybackAttributes.ContentState(
            trackTitle: track.title,
            artistName: track.artist,
            qualityBadge: track.shortQualityBadge,
            isPlaying: isPlaying,
            isLossless: track.isLossless,
            elapsedSeconds: currentTime,
            durationSeconds: duration,
            artworkFileName: thumbName,
            primaryHex: track.primaryHex,
            secondaryHex: track.secondaryHex,
            updatedAt: Date()
        )

        if let existing = liveActivity {
            Task {
                await existing.update(ActivityContent(state: state, staleDate: nil))
            }
        } else {
            let attrs = CadencePlaybackAttributes()
            liveActivity = try? Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
        }
        lastLiveActivityUpdate = Date()
    }

    private func updateLiveActivity(force: Bool) {
        guard let existing = liveActivity, let track = currentTrack else { return }
        if !force && Date().timeIntervalSince(lastLiveActivityUpdate) < 5.0 { return }
        let thumbName = prepareLiveActivityArtwork(for: track)
        let state = CadencePlaybackAttributes.ContentState(
            trackTitle: track.title,
            artistName: track.artist,
            qualityBadge: track.shortQualityBadge,
            isPlaying: isPlaying,
            isLossless: track.isLossless,
            elapsedSeconds: currentTime,
            durationSeconds: duration,
            artworkFileName: thumbName,
            primaryHex: track.primaryHex,
            secondaryHex: track.secondaryHex,
            updatedAt: Date()
        )
        lastLiveActivityUpdate = Date()
        Task {
            await existing.update(ActivityContent(state: state, staleDate: nil))
        }
    }
}
