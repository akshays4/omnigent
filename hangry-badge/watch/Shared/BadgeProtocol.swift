// BadgeProtocol.swift - Hangry Badge BLE protocol, version 1.
//
// Pure Swift + Foundation. No Apple-only frameworks, so it also builds and
// tests on Linux (see watch/Package.swift).
// Keep in sync with firmware/HangryBadge/badge_core.h and docs/SPEC.md.

import Foundation

public enum Mood: UInt8, Codable, Equatable {
    case fed = 0
    case hangry = 1
}

public enum BadgeProtocol {
    public static let version: UInt8 = 1

    public static let serviceUUID = "D136EF53-2A69-4708-A247-0301F92957E6"
    public static let commandUUID = "D136EF54-2A69-4708-A247-0301F92957E6"
    public static let statusUUID = "D136EF55-2A69-4708-A247-0301F92957E6"

    /// The badge clamps longer FED times to this value (24 h).
    public static let maxFedSeconds: UInt32 = 86_400
    public static let minButtonWindowSeconds: UInt32 = 600
    public static let maxButtonWindowSeconds: UInt32 = 86_400

    public static let defaultKey: UInt32 = 0x2B1D_4E7A

    public enum Opcode: UInt8 {
        /// arg = seconds of FED, then the badge shows HANGRY. 0 = HANGRY now.
        case setFedFor = 0x01
        /// arg = FED seconds the badge uses when its button is pressed.
        case setButtonWindow = 0x02
    }

    /// 10 bytes: version, opcode, key (UInt32 LE), arg (UInt32 LE).
    public static func command(_ opcode: Opcode, key: UInt32, arg: UInt32) -> Data {
        var bytes: [UInt8] = [version, opcode.rawValue]
        bytes += littleEndian(key)
        bytes += littleEndian(arg)
        return Data(bytes)
    }

    /// Parses "2B1D4E7A" or "0x2B1D4E7A" (upper or lower case).
    public static func parseKey(_ text: String) -> UInt32? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("0x") { s = String(s.dropFirst(2)) }
        guard !s.isEmpty, s.count <= 8 else { return nil }
        return UInt32(s, radix: 16)
    }

    public static func keyString(_ key: UInt32) -> String {
        String(format: "%08X", key)
    }

    static func littleEndian(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }
}

public struct BadgeStatus: Equatable {
    public enum CommandResult: UInt8 {
        case ok = 0, badLength = 1, badVersion = 2, badKey = 3, badOpcode = 4, badArg = 5
        case noCommandYet = 0xFF
    }

    public enum LocalEvent: UInt8 {
        case none = 0
        case meal = 1    // short press on the badge
        case hangry = 2  // long press on the badge
    }

    public let mood: Mood
    /// nil when the badge does not know.
    public let batteryPercent: UInt8?
    /// nil for an unknown code.
    public let lastResult: CommandResult?
    public let secondsUntilHangry: UInt32
    public let localEvent: LocalEvent
    /// nil when there is no local event.
    public let secondsSinceLocalEvent: UInt32?

    /// 13 bytes: version, mood, battery, result, secs until hangry (UInt32 LE),
    /// local event, secs since local event (UInt32 LE).
    public init?(data: Data) {
        let b = [UInt8](data)
        guard b.count == 13, b[0] == BadgeProtocol.version, let mood = Mood(rawValue: b[1]) else {
            return nil
        }
        func u32(_ i: Int) -> UInt32 {
            UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
        }
        self.mood = mood
        self.batteryPercent = b[2] <= 100 ? b[2] : nil
        self.lastResult = CommandResult(rawValue: b[3])
        self.secondsUntilHangry = u32(4)
        let event = LocalEvent(rawValue: b[8]) ?? .none
        self.localEvent = event
        let since = u32(9)
        self.secondsSinceLocalEvent = (event == .none || since == 0xFFFF_FFFF) ? nil : since
    }
}
