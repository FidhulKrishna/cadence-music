import CoreHaptics
import Foundation
import UIKit

@MainActor
public final class HapticEngine {
    public static let shared = HapticEngine()

    public var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "cadence.haptics.enabled") == nil { return true }
            return UserDefaults.standard.bool(forKey: "cadence.haptics.enabled")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "cadence.haptics.enabled")
        }
    }

    public var intensityScale: Float {
        get {
            if UserDefaults.standard.object(forKey: "cadence.haptics.intensity") == nil { return 1.0 }
            return UserDefaults.standard.float(forKey: "cadence.haptics.intensity")
        }
        set {
            UserDefaults.standard.set(min(max(newValue, 0.2), 1.0), forKey: "cadence.haptics.intensity")
        }
    }

    private var engine: CHHapticEngine?
    private var lastScrubHapticTime: TimeInterval = 0

    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    private let selectionGen = UISelectionFeedbackGenerator()
    private let notificationGen = UINotificationFeedbackGenerator()

    private init() {
        prepareEngine()
        prepareGenerators()
    }

    public func prepareGenerators() {
        lightImpact.prepare()
        mediumImpact.prepare()
        softImpact.prepare()
        rigidImpact.prepare()
        selectionGen.prepare()
        notificationGen.prepare()
    }

    private func prepareEngine() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let newEngine = try CHHapticEngine()
            newEngine.playsHapticsOnly = true
            newEngine.isAutoShutdownEnabled = true
            newEngine.resetHandler = { [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            newEngine.stoppedHandler = { _ in }
            try newEngine.start()
            engine = newEngine
        } catch {
            engine = nil
        }
    }

    private func playEvents(_ events: [CHHapticEvent]) {
        guard isEnabled else { return }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            mediumImpact.impactOccurred()
            return
        }
        if engine == nil {
            prepareEngine()
        }
        guard let engine else {
            mediumImpact.impactOccurred()
            return
        }
        do {
            try engine.start()
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            mediumImpact.impactOccurred()
        }
    }

    public func tabSwitch() {
        guard isEnabled else { return }
        softImpact.impactOccurred(intensity: CGFloat(0.52 * intensityScale))
    }

    public func cardTap() {
        guard isEnabled else { return }
        lightImpact.impactOccurred(intensity: CGFloat(0.65 * intensityScale))
    }

    public func playToggle(isPlaying: Bool) {
        guard isEnabled else { return }
        let s = intensityScale
        if isPlaying {
            let punch = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.78 * s),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.42)
                ],
                relativeTime: 0
            )
            let spring = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.38 * s),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.75)
                ],
                relativeTime: 0.055
            )
            playEvents([punch, spring])
        } else {
            let damp = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55 * s),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.28)
                ],
                relativeTime: 0
            )
            playEvents([damp])
        }
    }

    public func trackChange() {
        guard isEnabled else { return }
        let s = intensityScale
        let e1 = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.62 * s),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6)
            ],
            relativeTime: 0
        )
        let e2 = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.34 * s),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85)
            ],
            relativeTime: 0.06
        )
        playEvents([e1, e2])
    }

    public func scrubTick() {
        guard isEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastScrubHapticTime >= 0.032 else { return }
        lastScrubHapticTime = now
        selectionGen.selectionChanged()
    }

    public func favoriteHeart(isLiked: Bool) {
        guard isEnabled else { return }
        let s = intensityScale
        if isLiked {
            let lub = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55 * s),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35)
                ],
                relativeTime: 0
            )
            let dub = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.92 * s),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.62)
                ],
                relativeTime: 0.105
            )
            playEvents([lub, dub])
        } else {
            softImpact.impactOccurred(intensity: CGFloat(0.45 * s))
        }
    }

    public func downloadComplete() {
        guard isEnabled else { return }
        let s = intensityScale
        let pulses = [
            (0.0, Float(0.45 * s), Float(0.4)),
            (0.08, Float(0.65 * s), Float(0.65)),
            (0.16, Float(0.90 * s), Float(0.85))
        ].map { t, i, sh in
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: i),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sh)
                ],
                relativeTime: t
            )
        }
        playEvents(pulses)
    }

    public func rigidConfirm() {
        guard isEnabled else { return }
        rigidImpact.impactOccurred(intensity: CGFloat(0.75 * intensityScale))
    }

    public func error() {
        guard isEnabled else { return }
        notificationGen.notificationOccurred(.error)
    }
}
