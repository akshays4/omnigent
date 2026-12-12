// SharedState.swift - The state that the watch app shares with its
// complication (widget). Both targets include this file.
//
// IMPORTANT: set `appGroup` to the App Group you add in Xcode for BOTH the
// watch app target and the widget target (docs/BUILD.md, step 5).

import Foundation

public struct SharedState: Codable, Equatable {
    public static let appGroup = "group.com.example.hangrybadge"
    static let storageKey = "hangry.sharedState"

    public var mood: Mood
    /// When FED: the time the badge flips to HANGRY. nil when HANGRY.
    public var hangryAt: Date?
    public var reason: String
    public var updatedAt: Date

    public init(mood: Mood, hangryAt: Date?, reason: String, updatedAt: Date) {
        self.mood = mood
        self.hangryAt = hangryAt
        self.reason = reason
        self.updatedAt = updatedAt
    }

    /// The mood at a later time, with no new data: FED until hangryAt, then HANGRY.
    public func mood(at date: Date) -> Mood {
        guard mood == .fed, let at = hangryAt else { return .hangry }
        return date < at ? .fed : .hangry
    }

    public static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> SharedState? {
        guard let data = defaults?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(SharedState.self, from: data)
    }

    public func save(to defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults?.set(data, forKey: Self.storageKey)
    }
}
