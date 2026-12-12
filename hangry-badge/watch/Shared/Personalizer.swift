// Personalizer.swift - Learns her own FED windows from her button presses.
//
// Labels:
//   "I ate"            -> a meal (start of a FED period)
//   "I'm hangry"       -> the end of that FED period (an observed interval)
//   "Not hungry (+1h)" -> she was still fed at that time (used only in the log)
//
// For each meal size: learned hours = blend of the default and the median of
// her observed meal -> hangry intervals. The blend weight grows with data:
//   w = n / (n + priorWeight). With 5 presses, w = 0.5.
// It starts after `minSamples` presses for that meal size.
//
// Accuracy = median of |predicted hangry time - actual hangry press|.
//
// Pure Swift + Foundation (testable on Linux).

import Foundation

public struct LabelSnapshot: Codable, Equatable {
    public var heartRateBpm: Double?
    public var hrvSdnnMs: Double?
    public var restingHeartRateBpm: Double?
    public var activeKcalSinceMeal: Double?
    public var glucoseMgdl: Double?

    public init(heartRateBpm: Double? = nil, hrvSdnnMs: Double? = nil,
                restingHeartRateBpm: Double? = nil, activeKcalSinceMeal: Double? = nil,
                glucoseMgdl: Double? = nil) {
        self.heartRateBpm = heartRateBpm
        self.hrvSdnnMs = hrvSdnnMs
        self.restingHeartRateBpm = restingHeartRateBpm
        self.activeKcalSinceMeal = activeKcalSinceMeal
        self.glucoseMgdl = glucoseMgdl
    }
}

public struct LabelEvent: Codable, Equatable {
    public enum Kind: String, Codable {
        case meal
        case hangry
        case notHungry
    }

    public var date: Date
    public var kind: Kind
    public var mealSize: MealSize?          // for .meal
    public var source: MealSource           // where the press came from
    /// For .hangry: the time the app predicted, if it had one.
    public var predictedHangryAt: Date?
    public var snapshot: LabelSnapshot?

    public init(date: Date, kind: Kind, mealSize: MealSize? = nil, source: MealSource,
                predictedHangryAt: Date? = nil, snapshot: LabelSnapshot? = nil) {
        self.date = date
        self.kind = kind
        self.mealSize = mealSize
        self.source = source
        self.predictedHangryAt = predictedHangryAt
        self.snapshot = snapshot
    }
}

public struct LearnedWindow: Equatable {
    public var size: MealSize
    public var hours: Double
    public var samples: Int
    public var observedMedianHours: Double?
}

public struct AccuracyReport: Equatable {
    /// Hangry presses that had a prediction.
    public var samples: Int
    /// Median of |predicted - actual|, in minutes. nil with no samples.
    public var medianAbsErrorMinutes: Double?
    /// Share of presses where the prediction was within 30 minutes.
    public var within30MinShare: Double?
}

public enum Personalizer {
    public static let minSamples = 3
    public static let priorWeight = 5.0
    /// Intervals outside this range are not used (forgot to log, etc.).
    public static let minIntervalHours = 0.5
    public static let maxIntervalHours = 12.0

    /// Observed meal -> hangry intervals, in hours, for one meal size.
    public static func intervals(for size: MealSize, in events: [LabelEvent]) -> [Double] {
        let sorted = events.sorted { $0.date < $1.date }
        var result: [Double] = []
        var openMeal: LabelEvent?
        for e in sorted {
            switch e.kind {
            case .meal:
                openMeal = e
            case .hangry:
                if let meal = openMeal, meal.mealSize == size {
                    let hours = e.date.timeIntervalSince(meal.date) / 3600
                    if hours >= minIntervalHours && hours <= maxIntervalHours {
                        result.append(hours)
                    }
                }
                openMeal = nil  // one interval per meal
            case .notHungry:
                break
            }
        }
        return result
    }

    public static func learnedWindow(for size: MealSize, events: [LabelEvent],
                                     defaults: HungerSettings) -> LearnedWindow {
        let base = defaults.sanitized().hours(for: size)
        let obs = intervals(for: size, in: events)
        guard obs.count >= minSamples, let med = median(obs) else {
            return LearnedWindow(size: size, hours: base, samples: obs.count,
                                 observedMedianHours: median(obs))
        }
        let w = Double(obs.count) / (Double(obs.count) + priorWeight)
        let hours = min(max(w * med + (1 - w) * base, 0.5), 12)
        return LearnedWindow(size: size, hours: hours, samples: obs.count, observedMedianHours: med)
    }

    /// Settings with learned windows put in place of the defaults.
    public static func personalized(_ settings: HungerSettings, events: [LabelEvent]) -> HungerSettings {
        var s = settings
        s.snackHours = learnedWindow(for: .snack, events: events, defaults: settings).hours
        s.mealHours = learnedWindow(for: .meal, events: events, defaults: settings).hours
        s.feastHours = learnedWindow(for: .feast, events: events, defaults: settings).hours
        return s.sanitized()
    }

    public static func accuracy(of events: [LabelEvent]) -> AccuracyReport {
        let errors = events.compactMap { e -> Double? in
            guard e.kind == .hangry, let p = e.predictedHangryAt else { return nil }
            return abs(p.timeIntervalSince(e.date)) / 60
        }
        guard !errors.isEmpty else {
            return AccuracyReport(samples: 0, medianAbsErrorMinutes: nil, within30MinShare: nil)
        }
        let within = Double(errors.filter { $0 <= 30 }.count) / Double(errors.count)
        return AccuracyReport(samples: errors.count, medianAbsErrorMinutes: median(errors),
                              within30MinShare: within)
    }

    /// CSV for your own analysis (spreadsheet, Python). One row per label.
    public static func csv(_ events: [LabelEvent]) -> String {
        let iso = ISO8601DateFormatter()
        func num(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "" }
        var lines = ["time,kind,meal_size,source,predicted_hangry_at,heart_rate_bpm,hrv_sdnn_ms,resting_hr_bpm,active_kcal_since_meal,glucose_mgdl"]
        for e in events.sorted(by: { $0.date < $1.date }) {
            let s = e.snapshot
            lines.append([
                iso.string(from: e.date), e.kind.rawValue, e.mealSize?.rawValue ?? "",
                e.source.rawValue, e.predictedHangryAt.map { iso.string(from: $0) } ?? "",
                num(s?.heartRateBpm), num(s?.hrvSdnnMs), num(s?.restingHeartRateBpm),
                num(s?.activeKcalSinceMeal), num(s?.glucoseMgdl),
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }
}
