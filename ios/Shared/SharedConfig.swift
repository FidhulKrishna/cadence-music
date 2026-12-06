import Foundation

public enum CadenceShared {
    public static let appGroupID = "group.com.cadence.music"
    public static let urlScheme = "cadence"

    public enum DarwinNotification {
        public static let togglePlayback = "com.cadence.music.darwin.togglePlayback"
        public static let nextTrack = "com.cadence.music.darwin.nextTrack"
        public static let previousTrack = "com.cadence.music.darwin.previousTrack"
        public static let sharedInboxUpdated = "com.cadence.music.darwin.sharedInboxUpdated"
    }

    public static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    public static var liveActivityArtworkDirectory: URL? {
        guard let root = sharedContainerURL else { return nil }
        let dir = root.appendingPathComponent("LiveArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var sharedAudioInboxDirectory: URL? {
        guard let root = sharedContainerURL else { return nil }
        let dir = root.appendingPathComponent("SharedAudioInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }
}

public struct PendingShareItem: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public let rawInput: String
    public let hintTitle: String?
    public let hintArtist: String?
    public let jobIDOnServer: String?
    public let mode: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        rawInput: String,
        hintTitle: String? = nil,
        hintArtist: String? = nil,
        jobIDOnServer: String? = nil,
        mode: String = "smart",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.rawInput = rawInput
        self.hintTitle = hintTitle
        self.hintArtist = hintArtist
        self.jobIDOnServer = jobIDOnServer
        self.mode = mode
        self.createdAt = createdAt
    }
}

public struct LocalSourceEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var kind: String
    public var enabled: Bool
    public var baseURL: String
    public var apiKey: String
    public var username: String
    public var password: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: String,
        enabled: Bool = true,
        baseURL: String = "",
        apiKey: String = "",
        username: String = "",
        password: String = ""
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.enabled = enabled
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.username = username
        self.password = password
    }
}

public final class SharedAppGroupStore {
    public static let shared = SharedAppGroupStore()

    private enum Keys {
        static let serverBaseURL = "cadence.companion.baseURL"
        static let apiToken = "cadence.companion.apiToken"
        static let useCompanionServer = "cadence.companion.enabled"
        static let autoDownload = "cadence.companion.autoDownload"
        static let preferLossless = "cadence.companion.preferLossless"
        static let pendingShares = "cadence.shared.pendingQueue"
        static let pendingAudioFiles = "cadence.shared.pendingAudioFiles"
        static let localSources = "cadence.local.freeSources"
    }

    private init() {}

    public var useCompanionServer: Bool {
        get {
            if CadenceShared.sharedDefaults.object(forKey: Keys.useCompanionServer) == nil { return false }
            return CadenceShared.sharedDefaults.bool(forKey: Keys.useCompanionServer)
        }
        set { CadenceShared.sharedDefaults.set(newValue, forKey: Keys.useCompanionServer) }
    }

    public var serverBaseURL: String {
        get { CadenceShared.sharedDefaults.string(forKey: Keys.serverBaseURL) ?? "http://127.0.0.1:8742" }
        set { CadenceShared.sharedDefaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.serverBaseURL) }
    }

    public var apiToken: String {
        get { CadenceShared.sharedDefaults.string(forKey: Keys.apiToken) ?? "" }
        set { CadenceShared.sharedDefaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.apiToken) }
    }

    public var autoDownloadSharedLinks: Bool {
        get {
            if CadenceShared.sharedDefaults.object(forKey: Keys.autoDownload) == nil { return true }
            return CadenceShared.sharedDefaults.bool(forKey: Keys.autoDownload)
        }
        set { CadenceShared.sharedDefaults.set(newValue, forKey: Keys.autoDownload) }
    }

    public var preferLossless: Bool {
        get {
            if CadenceShared.sharedDefaults.object(forKey: Keys.preferLossless) == nil { return true }
            return CadenceShared.sharedDefaults.bool(forKey: Keys.preferLossless)
        }
        set { CadenceShared.sharedDefaults.set(newValue, forKey: Keys.preferLossless) }
    }

    public func loadPendingShares() -> [PendingShareItem] {
        guard let data = CadenceShared.sharedDefaults.data(forKey: Keys.pendingShares),
              let items = try? JSONDecoder().decode([PendingShareItem].self, from: data) else {
            return []
        }
        return items
    }

    public func appendPendingShare(_ item: PendingShareItem) {
        var current = loadPendingShares()
        current.insert(item, at: 0)
        if let data = try? JSONEncoder().encode(current) {
            CadenceShared.sharedDefaults.set(data, forKey: Keys.pendingShares)
        }
        CadenceShared.postDarwinNotification(CadenceShared.DarwinNotification.sharedInboxUpdated)
    }

    public func drainPendingShares() -> [PendingShareItem] {
        let items = loadPendingShares()
        if !items.isEmpty {
            CadenceShared.sharedDefaults.removeObject(forKey: Keys.pendingShares)
        }
        return items
    }

    public func appendPendingAudioFileName(_ fileName: String) {
        var list = CadenceShared.sharedDefaults.stringArray(forKey: Keys.pendingAudioFiles) ?? []
        if !list.contains(fileName) {
            list.append(fileName)
            CadenceShared.sharedDefaults.set(list, forKey: Keys.pendingAudioFiles)
        }
        CadenceShared.postDarwinNotification(CadenceShared.DarwinNotification.sharedInboxUpdated)
    }

    public func drainPendingAudioFileNames() -> [String] {
        let list = CadenceShared.sharedDefaults.stringArray(forKey: Keys.pendingAudioFiles) ?? []
        if !list.isEmpty {
            CadenceShared.sharedDefaults.removeObject(forKey: Keys.pendingAudioFiles)
        }
        return list
    }

    public func loadLocalSources() -> [LocalSourceEntry] {
        if let data = CadenceShared.sharedDefaults.data(forKey: Keys.localSources),
           let decoded = try? JSONDecoder().decode([LocalSourceEntry].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        let defaults = [
            LocalSourceEntry(
                id: "internet_archive",
                name: "Internet Archive (Open FLAC)",
                kind: "internet_archive",
                enabled: true,
                baseURL: "https://archive.org"
            ),
            LocalSourceEntry(
                id: "jamendo_cc",
                name: "Jamendo Creative Commons",
                kind: "jamendo",
                enabled: false,
                baseURL: "https://api.jamendo.com/v3.0"
            )
        ]
        saveLocalSources(defaults)
        return defaults
    }

    public func saveLocalSources(_ sources: [LocalSourceEntry]) {
        if let data = try? JSONEncoder().encode(sources) {
            CadenceShared.sharedDefaults.set(data, forKey: Keys.localSources)
        }
    }
}
