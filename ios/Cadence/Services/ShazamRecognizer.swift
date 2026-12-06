import AVFoundation
import Foundation
import ShazamKit

@MainActor
public final class ShazamRecognizer: NSObject, ObservableObject, SHSessionDelegate {
    public static let shared = ShazamRecognizer()

    @Published public private(set) var isListening: Bool = false
    @Published public private(set) var statusText: String = ""
    @Published public private(set) var matchedTitle: String?
    @Published public private(set) var matchedArtist: String?
    @Published public private(set) var matchedArtworkURL: URL?

    private var audioEngine: AVAudioEngine?
    private var session: SHSession?

    private override init() {
        super.init()
    }

    public func startListening() {
        guard !isListening else {
            stopListening()
            return
        }
        matchedTitle = nil
        matchedArtist = nil
        matchedArtworkURL = nil
        statusText = "Listening for song..."

        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !granted {
                    self.statusText = "Microphone permission needed to listen"
                    HapticEngine.shared.error()
                    return
                }
                self.beginAudioCapture()
            }
        }
    }

    private func beginAudioCapture() {
        do {
            let avSession = AVAudioSession.sharedInstance()
            try avSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try avSession.setActive(true)

            let engine = AVAudioEngine()
            let shSession = SHSession()
            shSession.delegate = self

            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak shSession] buffer, time in
                shSession?.matchStreamingBuffer(buffer, at: time)
            }

            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.session = shSession
            self.isListening = true
            HapticEngine.shared.cardTap()
        } catch {
            self.statusText = "Could not access microphone"
            HapticEngine.shared.error()
        }
    }

    public func stopListening() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        session = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    nonisolated public func session(_ session: SHSession, didFind match: SHMatch) {
        let item = match.mediaItems.first
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopListening()
            if let item {
                self.matchedTitle = item.title
                self.matchedArtist = item.artist
                self.matchedArtworkURL = item.artworkURL
                self.statusText = "Identified: \(item.artist ?? "") — \(item.title ?? "")"
                HapticEngine.shared.downloadComplete()
            }
        }
    }

    nonisolated public func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopListening()
            self.statusText = "No song match found — try closer to speaker"
            HapticEngine.shared.error()
        }
    }
}
