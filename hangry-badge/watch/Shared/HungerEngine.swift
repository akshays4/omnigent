// HungerEngine.swift - Decides "hangry" or "well fed".
//
// Pure Swift + Foundation. No HealthKit here: the app reads HealthKit and
// passes plain values in. This keeps the rules testable on any computer.
//
// The rules (docs/SPEC.md section 4):
//   1. An override from the user wins ("I'm hangry now", "Not hungry").
//   2. No meal logged -> HANGRY.
//   3. Each meal gives a FED window: snack 2 h, meal 4 h, feast 5.5 h.
//   4. Exercise above a normal level makes the window shorter.
//   5. Live CGM glucose that is low, or low and falling fast -> HANGRY.

import Foundation

// MARK: - Inputs

public enum MealSize: String, Codable, CaseIterable, Equatable {
    case snack, meal, feast
}

public enum MealSource: String, Codable, Equatable {
    case watch        // a button in the watch app
    case badgeButton  // the button on the badge
    case healthLog    // food logged in Apple Health by another app
}

public struct Meal: Codable, Equatable {
    public var date: Date
    public var size: MealSize
    public var source: MealSource

    public init(date: Date, size: MealSize, source: MealSource) {
        self.date = date
        self.size = size
        self.source = source
    }
}

public struct GlucoseReading: Equatable {
    public var date: Date
    public var mgdl: Double

    public init(date: Date, mgdl: Double) {
        self.date = date
        self.mgdl = mgdl
    }
}

/// One dietary-energy sample from Apple Health.
public struct FoodEntry: Equatable {
    public var date: Date
    public var kcal: Double

    public init(date: Date, kcal: Double) {
        self.date = date
        self.kcal = kcal
    }
}

/// A mood that the user set by hand.
/// HANGRY lasts until the next meal (until == nil).
/// FED ("Not hungry") lasts until `until`.
public struct MoodOverride: Codable, Equatable {
    public var mood: Mood
    public var createdAt: Date
    public var until: Date?

    public init(mood: Mood, createdAt: Date, until: Date?) {
        self.mood = mood
        self.createdAt = createdAt
        self.until = until
    }
}

public struct HungerSettings: Codable, Equatable {
    // FED windows, in hours.
    public var snackHours = 2.0
    public var mealHours = 4.0
    public var feastHours = 5.5

    // Exercise. Active energy above the baseline makes the window shorter.
    public var activityEnabled = true
    public var activityBaselineKcalPerHour = 30.0
    public var activityMinutesPer100Kcal = 15.0
    public var activityMaxShare = 0.5  // never cut more than half the window

    // Glucose from a CGM, through Apple Health. Only fresh readings count.
    public var glucoseEnabled = true
    public var glucoseLowMgdl = 70.0
    public var glucoseDropFloorMgdl = 90.0
    public var glucoseDropRateMgdlPerMin = 1.0
    public var glucoseMaxAgeMinutes = 20.0
    public var glucoseGraceAfterMealMinutes = 30.0

    // Food logged in Apple Health by other apps counts as a meal.
    public var healthLogMealsEnabled = true
    public var healthLogMinMealKcal = 150.0
    public var healthLogGroupMinutes = 45.0
    public var healthLogDedupeMinutes = 60.0

    // Learn her own FED windows from her presses (see Personalizer.swift).
    public var learningEnabled = true

    public init() {}

    public func hours(for size: MealSize) -> Double {
        switch size {
        case .snack: return snackHours
        case .meal: return mealHours
        case .feast: return feastHours
        }
    }

    /// Returns a copy with every value inside a safe range.
    public func sanitized() -> HungerSettings {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
            v.isFinite ? min(max(v, lo), hi) : lo
        }
        var s = self
        s.snackHours = clamp(snackHours, 0.5, 12)
        s.mealHours = clamp(mealHours, 0.5, 12)
        s.feastHours = clamp(feastHours, 0.5, 12)
        s.activityBaselineKcalPerHour = clamp(activityBaselineKcalPerHour, 0, 300)
        s.activityMinutesPer100Kcal = clamp(activityMinutesPer100Kcal, 0, 60)
        s.activityMaxShare = clamp(activityMaxShare, 0, 0.9)
        s.glucoseLowMgdl = clamp(glucoseLowMgdl, 40, 120)
        s.glucoseDropFloorMgdl = clamp(glucoseDropFloorMgdl, 40, 160)
        s.glucoseDropRateMgdlPerMin = clamp(glucoseDropRateMgdlPerMin, 0.2, 5)
        s.glucoseMaxAgeMinutes = clamp(glucoseMaxAgeMinutes, 5, 60)
        s.glucoseGraceAfterMealMinutes = clamp(glucoseGraceAfterMealMinutes, 0, 120)
        s.healthLogMinMealKcal = clamp(healthLogMinMealKcal, 0, 2000)
        s.healthLogGroupMinutes = clamp(healthLogGroupMinutes, 5, 180)
        s.healthLogDedupeMinutes = clamp(healthLogDedupeMinutes, 0, 240)
        return s
    }
}

// MARK: - Output

public struct HungerDecision: Equatable {
    public var mood: Mood
    /// 0 when HANGRY. Otherwise 1 ... BadgeProtocol.maxFedSeconds.
    public var secondsUntilHangry: UInt32
    /// nil when HANGRY.
    public var hangryAt: Date?
    public var reason: String

    static func hangry(_ reason: String) -> HungerDecision {
        HungerDecision(mood: .hangry, secondsUntilHangry: 0, hangryAt: nil, reason: reason)
    }

    static func fed(until hangryAt: Date, now: Date, reason: String) -> HungerDecision {
        let raw = hangryAt.timeIntervalSince(now).rounded(.up)
        let capped = min(max(raw, 1), Double(BadgeProtocol.maxFedSeconds))
        return HungerDecision(mood: .fed, secondsUntilHangry: UInt32(capped),
                              hangryAt: hangryAt, reason: reason)
    }
}

// MARK: - Engine

public enum HungerEngine {
    public static func decide(
        now: Date,
        lastMeal: Meal?,
        activeKcalSinceMeal: Double,
        glucose: [GlucoseReading],
        override: MoodOverride?,
        settings rawSettings: HungerSettings
    ) -> HungerDecision {
        let settings = rawSettings.sanitized()
        let mealHangryAt = lastMeal.map {
            hangryTime(for: $0, activeKcal: activeKcalSinceMeal, now: now, settings: settings)
        }

        // 1. Override. It counts only if no meal came after it.
        if let o = override, o.createdAt >= (lastMeal?.date ?? .distantPast) {
            let expired = o.until.map { $0 <= now } ?? false
            if !expired {
                switch o.mood {
                case .hangry:
                    return .hangry("You said you are hangry")
                case .fed:
                    let until = o.until ?? now.addingTimeInterval(3600)
                    let target = max(until, mealHangryAt ?? until)
                    return .fed(until: target, now: now, reason: "You said you are not hungry")
                }
            }
        }

        // 2. No meal.
        guard let meal = lastMeal, let hangryAt = mealHangryAt else {
            return .hangry("No meal logged yet")
        }

        // 5. Glucose.
        if let glucoseReason = glucoseReason(glucose, now: now, lastMeal: meal, settings: settings) {
            return .hangry(glucoseReason)
        }

        // 3 + 4. Time since the meal, with exercise.
        let sinceMeal = max(0, now.timeIntervalSince(meal.date))
        if hangryAt <= now {
            return .hangry("Last \(meal.size.rawValue) \(formatDuration(sinceMeal)) ago")
        }
        return .fed(until: hangryAt, now: now,
                    reason: "Had a \(meal.size.rawValue) \(formatDuration(sinceMeal)) ago")
    }

    /// The time when a meal stops keeping her fed.
    public static func hangryTime(for meal: Meal, activeKcal: Double, now: Date,
                                  settings: HungerSettings) -> Date {
        let window = settings.hours(for: meal.size) * 3600
        var cut = 0.0
        if settings.activityEnabled, activeKcal.isFinite {
            let hours = max(0, now.timeIntervalSince(meal.date)) / 3600
            let extraKcal = max(0, activeKcal - settings.activityBaselineKcalPerHour * hours)
            cut = min(extraKcal / 100 * settings.activityMinutesPer100Kcal * 60,
                      window * settings.activityMaxShare)
        }
        return meal.date.addingTimeInterval(window - cut)
    }

    /// Returns a reason text when glucose says HANGRY, else nil.
    public static func glucoseReason(_ readings: [GlucoseReading], now: Date, lastMeal: Meal?,
                                     settings: HungerSettings) -> String? {
        guard settings.glucoseEnabled else { return nil }
        if let meal = lastMeal,
           now.timeIntervalSince(meal.date) < settings.glucoseGraceAfterMealMinutes * 60 {
            return nil  // glucose needs time to rise after food
        }
        let sorted = readings
            .filter { $0.mgdl.isFinite && $0.mgdl > 0 && $0.date <= now.addingTimeInterval(60) }
            .sorted { $0.date < $1.date }
        guard let latest = sorted.last,
              now.timeIntervalSince(latest.date) <= settings.glucoseMaxAgeMinutes * 60 else {
            return nil  // no fresh reading
        }
        if latest.mgdl < settings.glucoseLowMgdl {
            return "Glucose low (\(Int(latest.mgdl.rounded())) mg/dL)"
        }
        // Trend: compare with the reading nearest to 15 min before the latest.
        let candidates = sorted.filter {
            let age = latest.date.timeIntervalSince($0.date)
            return age >= 10 * 60 && age <= 30 * 60
        }
        guard let older = candidates.min(by: {
            abs(latest.date.timeIntervalSince($0.date) - 900) <
                abs(latest.date.timeIntervalSince($1.date) - 900)
        }) else { return nil }
        let minutes = latest.date.timeIntervalSince(older.date) / 60
        let slope = (latest.mgdl - older.mgdl) / minutes
        if latest.mgdl < settings.glucoseDropFloorMgdl && slope <= -settings.glucoseDropRateMgdlPerMin {
            return "Glucose falling fast (\(Int(latest.mgdl.rounded())) mg/dL)"
        }
        return nil
    }

    /// "45 min", "4 h 05 min".
    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds) / 60)
        let h = total / 60
        let m = total % 60
        return h == 0 ? "\(m) min" : String(format: "%d h %02d min", h, m)
    }
}

// MARK: - Meals from Apple Health food logs

public enum MealDetector {
    /// Groups food entries into meals and returns the newest meal that is
    /// clearly newer than `lastMealDate`. Returns nil if there is none.
    public static func newestMeal(from entries: [FoodEntry], lastMealDate: Date?,
                                  settings rawSettings: HungerSettings) -> Meal? {
        let settings = rawSettings.sanitized()
        guard settings.healthLogMealsEnabled else { return nil }
        var groups: [(start: Date, kcal: Double)] = []
        for entry in entries.sorted(by: { $0.date < $1.date }) where entry.kcal.isFinite && entry.kcal > 0 {
            if let last = groups.last,
               entry.date.timeIntervalSince(last.start) <= settings.healthLogGroupMinutes * 60 {
                groups[groups.count - 1].kcal += entry.kcal
            } else {
                groups.append((entry.date, entry.kcal))
            }
        }
        let after = (lastMealDate ?? .distantPast)
            .addingTimeInterval(settings.healthLogDedupeMinutes * 60)
        guard let group = groups.last(where: {
            $0.kcal >= settings.healthLogMinMealKcal && $0.start > after
        }) else { return nil }
        let size: MealSize = group.kcal < 300 ? .snack : (group.kcal < 800 ? .meal : .feast)
        return Meal(date: group.start, size: size, source: .healthLog)
    }
}

// MARK: - Events from the badge button

public enum BadgeEventImporter {
    public enum Action: Equatable {
        case none
        case meal(Date)    // log a meal at this time
        case hangry(Date)  // set a HANGRY override at this time
    }

    /// Two clocks and BLE delay give a small error. Events this close count as the same.
    public static let tolerance: TimeInterval = 120

    public static func action(for status: BadgeStatus, now: Date, lastMeal: Meal?,
                              override: MoodOverride?) -> Action {
        guard let seconds = status.secondsSinceLocalEvent else { return .none }
        let date = now.addingTimeInterval(-Double(seconds))
        switch status.localEvent {
        case .none:
            return .none
        case .meal:
            if let meal = lastMeal, date <= meal.date.addingTimeInterval(tolerance) { return .none }
            return .meal(date)
        case .hangry:
            if let meal = lastMeal, date <= meal.date { return .none }  // she ate after it
            if let o = override, o.createdAt >= date.addingTimeInterval(-tolerance) {
                return .none  // already imported, or a newer override exists
            }
            return .hangry(date)
        }
    }
}

// MARK: - Commands for one sync

public enum BadgeSync {
    /// The commands that make the badge match a decision.
    public static func commands(for decision: HungerDecision, settings: HungerSettings,
                                key: UInt32) -> [Data] {
        let windowSeconds = (settings.sanitized().mealHours * 3600).rounded()
        let window = UInt32(min(max(windowSeconds, Double(BadgeProtocol.minButtonWindowSeconds)),
                                Double(BadgeProtocol.maxButtonWindowSeconds)))
        return [
            BadgeProtocol.command(.setButtonWindow, key: key, arg: window),
            BadgeProtocol.command(.setFedFor, key: key, arg: decision.secondsUntilHangry),
        ]
    }
}
