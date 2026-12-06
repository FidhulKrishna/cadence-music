import AppIntents
import Foundation

public struct TogglePlaybackIntent: AudioPlaybackIntent, LiveActivityIntent {
    public static var title: LocalizedStringResource = "Play or Pause"
    public static var description = IntentDescription("Toggle playback in Cadence")

    public init() {}

    public func perform() async throws -> some IntentResult {
        CadenceShared.postDarwinNotification(CadenceShared.DarwinNotification.togglePlayback)
        return .result()
    }
}

public struct NextTrackIntent: AudioPlaybackIntent, LiveActivityIntent {
    public static var title: LocalizedStringResource = "Next Track"
    public static var description = IntentDescription("Skip to the next track in Cadence")

    public init() {}

    public func perform() async throws -> some IntentResult {
        CadenceShared.postDarwinNotification(CadenceShared.DarwinNotification.nextTrack)
        return .result()
    }
}

public struct PreviousTrackIntent: AudioPlaybackIntent, LiveActivityIntent {
    public static var title: LocalizedStringResource = "Previous Track"
    public static var description = IntentDescription("Return to the previous track in Cadence")

    public init() {}

    public func perform() async throws -> some IntentResult {
        CadenceShared.postDarwinNotification(CadenceShared.DarwinNotification.previousTrack)
        return .result()
    }
}
