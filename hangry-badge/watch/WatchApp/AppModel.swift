// AppModel.swift - App state: meals, overrides, labels, settings, and sync.
//
// Flow of one refresh:
//   1. Read Apple Health (food logs, active energy, glucose).
//   2. Run HungerEngine -> decision (mood + seconds until hangry).
//   3. Save it for the complication.
//   4. Send it to the badge. The badge then counts down on its own.

import Combine
import Foundation
import WatchKit
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var decision = HungerDecision(
        mood: .hangry, secondsUntilHangry: 0, hangryAt: nil, reason: "No meal logged yet")
    @Published private(set) var lastMeal: Meal?
    @Published private(set) var events: [LabelEvent] = []
    @Published var settings: HungerSettings {
        didSet {
            save(settings, Keys.settings)
            recompute()
        }
    }
    @Published var badgeKey: UInt32 {
        didSet { defaults.set(Int(badgeKey), forKey: Keys.badgeKey) }
    }

    let health = HealthStore()
    let badge = BadgeLink()

    private var override: MoodOverride?
    private var lastActiveKcal = 0.0
    private var lastGlucose: [GlucoseReading] = []
    private var started = false
    private let defaults = UserDefaults.standard
    private static let maxEvents = 1000

    private enum Keys {
        static let settings = "hangry.settings"
        static let lastMeal = "hangry.lastMeal"
        static let override = "hangry.override"
        static let events = "hangry.events"
        static let badgeKey = "hangry.badgeKey"
    }

    private init() {
        let d = UserDefaults.standard
        settings = AppModel.load(HungerSettings.self, Keys.settings, d) ?? HungerSettings()
        lastMeal = AppModel.load(Meal.self, Keys.lastMeal, d)
        override = AppModel.load(MoodOverride.self, Keys.override, d)
        events = AppModel.load([LabelEvent].self, Keys.events, d) ?? []
        if let stored = d.object(forKey: Keys.badgeKey) as? Int {
            badgeKey = UInt32(truncatingIfNeeded: stored)
        } else {
            badgeKey = BadgeProtocol.defaultKey
        }
        recompute()
    }

    // MARK: Derived values for the UI

    /// Settings with the learned windows, when learning is on.
    var effectiveSettings: HungerSettings {
        settings.learningEnabled ? Personalizer.personalized(settings, events: events) : settings.sanitized()
    }

    func learnedWindow(for size: MealSize) -> LearnedWindow {
        Personalizer.learnedWindow(for: size, events: events, defaults: settings)
    }

    var accuracy: AccuracyReport { Personalizer.accuracy(of: events) }
    var csvLog: String { Personalizer.csv(events) }

    // MARK: Life cycle

    /// refreshNow = false: the caller runs its own refresh (background task).
    func start(refreshNow: Bool = true) async {
        guard !started else { return }
        started = true
        badge.onStatus = { [weak self] status in
            Task { @MainActor in self?.handleBadgeStatus(status) }
        }
        await health.requestAuthorization()
        scheduleBackgroundRefresh()
        if refreshNow { _ = await refresh() }
    }

    func enterBackground() {
        badge.disconnectWhenIdle()
        scheduleBackgroundRefresh()
    }

    /// Next background refresh in about 15 min. watchOS decides the real time.
    /// Background time is given mainly to apps with a complication on the active face.
    func scheduleBackgroundRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date().addingTimeInterval(15 * 60), userInfo: nil
        ) { error in
            if let error { print("Background refresh not scheduled: \(error.localizedDescription)") }
        }
    }

    // MARK: User actions (buttons on the watch or the badge)

    func logMeal(_ size: MealSize, source: MealSource = .watch, at date: Date = Date()) {
        let meal = Meal(date: date, size: size, source: source)
        lastMeal = meal
        save(meal, Keys.lastMeal)
        override = nil
        clear(Keys.override)
        lastActiveKcal = 0
        recompute()
        Task {
            let snap = await health.snapshot(mealDate: nil, now: date)
            addEvent(LabelEvent(date: date, kind: .meal, mealSize: size, source: source, snapshot: snap))
            _ = await refresh()
        }
    }

    func setHangryNow(source: MealSource = .watch, at date: Date = Date()) {
        let predicted = lastMeal.map {
            HungerEngine.hangryTime(for: $0, activeKcal: lastActiveKcal, now: date, settings: effectiveSettings)
        }
        let o = MoodOverride(mood: .hangry, createdAt: date, until: nil)
        override = o
        save(o, Keys.override)
        recompute()
        let mealDate = lastMeal?.date
        Task {
            let snap = await health.snapshot(mealDate: mealDate, now: date)
            addEvent(LabelEvent(date: date, kind: .hangry, source: source,
                                predictedHangryAt: predicted, snapshot: snap))
            _ = await refresh()
        }
    }

    func notHungry(for hours: Double = 1) {
        let now = Date()
        let o = MoodOverride(mood: .fed, createdAt: now, until: now.addingTimeInterval(hours * 3600))
        override = o
        save(o, Keys.override)
        recompute()
        let mealDate = lastMeal?.date
        Task {
            let snap = await health.snapshot(mealDate: mealDate, now: now)
            addEvent(LabelEvent(date: now, kind: .notHungry, source: .watch, snapshot: snap))
            _ = await refresh()
        }
    }

    func clearLabelHistory() {
        events = []
        clear(Keys.events)
        recompute()
    }

    // MARK: Refresh and sync

    /// Reads Health, decides, updates the complication and syncs the badge.
    /// Returns true when the badge confirmed the new state.
    @discardableResult
    func refresh(timeout: TimeInterval = 12) async -> Bool {
        let now = Date()

        // Meals logged in other apps (food diary) count as meals.
        let food = await health.foodEntries(since: now.addingTimeInterval(-12 * 3600))
        if let found = MealDetector.newestMeal(from: food, lastMealDate: lastMeal?.date, settings: settings),
           found.date <= now {
            lastMeal = found
            save(found, Keys.lastMeal)
            addEvent(LabelEvent(date: found.date, kind: .meal, mealSize: found.size, source: .healthLog))
        }

        if let meal = lastMeal {
            lastActiveKcal = await health.activeKcal(from: meal.date, to: now)
        } else {
            lastActiveKcal = 0
        }
        if settings.glucoseEnabled {
            lastGlucose = await health.glucoseReadings(since: now.addingTimeInterval(-45 * 60))
        } else {
            lastGlucose = []
        }

        recompute(now: now)
        return await syncBadge(timeout: timeout)
    }

    private func syncBadge(timeout: TimeInterval) async -> Bool {
        let commands = BadgeSync.commands(for: decision, settings: effectiveSettings, key: badgeKey)
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            badge.sync(commands, timeout: timeout) { ok in cont.resume(returning: ok) }
        }
    }

    private func recompute(now: Date = Date()) {
        decision = HungerEngine.decide(now: now, lastMeal: lastMeal, activeKcalSinceMeal: lastActiveKcal,
                                       glucose: lastGlucose, override: override, settings: effectiveSettings)
        SharedState(mood: decision.mood, hangryAt: decision.hangryAt, reason: decision.reason,
                    updatedAt: now).save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func handleBadgeStatus(_ status: BadgeStatus) {
        switch BadgeEventImporter.action(for: status, now: Date(), lastMeal: lastMeal, override: override) {
        case .none:
            break
        case .meal(let date):
            logMeal(.meal, source: .badgeButton, at: date)
        case .hangry(let date):
            setHangryNow(source: .badgeButton, at: date)
        }
    }

    // MARK: Storage

    private func addEvent(_ e: LabelEvent) {
        events.append(e)
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
        save(events, Keys.events)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private func clear(_ key: String) { defaults.removeObject(forKey: key) }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ d: UserDefaults) -> T? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
