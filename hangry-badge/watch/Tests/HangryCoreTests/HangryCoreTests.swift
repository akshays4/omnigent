import Foundation
import XCTest
@testable import HangryCore

private let key: UInt32 = 0x2B1D_4E7A
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
private func data(fromHex s: String) -> Data {
    var bytes: [UInt8] = []
    var i = s.startIndex
    while i < s.endIndex {
        let j = s.index(i, offsetBy: 2)
        bytes.append(UInt8(s[i..<j], radix: 16)!)
        i = j
    }
    return Data(bytes)
}

final class ProtocolTests: XCTestCase {
    func testSharedVectors() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/vectors.txt")
        let text = try String(contentsOf: url, encoding: .utf8)
        var cmds = 0, statuses = 0
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: " ").map(String.init)
            if f[0] == "cmd" {
                let op = BadgeProtocol.Opcode(rawValue: UInt8(f[1])!)!
                let k = BadgeProtocol.parseKey(f[2])!
                let arg = UInt32(f[3])!
                XCTAssertEqual(hex(BadgeProtocol.command(op, key: k, arg: arg)), f[4])
                cmds += 1
            } else if f[0] == "status" {
                let s = try XCTUnwrap(BadgeStatus(data: data(fromHex: f[7])))
                XCTAssertEqual(s.mood.rawValue, UInt8(f[1])!)
                let batt = UInt8(f[2])!
                XCTAssertEqual(s.batteryPercent, batt <= 100 ? batt : nil)
                XCTAssertEqual(s.lastResult?.rawValue, UInt8(f[3])!)
                XCTAssertEqual(s.secondsUntilHangry, UInt32(f[4])!)
                XCTAssertEqual(s.localEvent.rawValue, UInt8(f[5])!)
                let since = UInt32(f[6])!
                XCTAssertEqual(s.secondsSinceLocalEvent, s.localEvent == .none ? nil : since)
                statuses += 1
            }
        }
        XCTAssertGreaterThanOrEqual(cmds, 5)
        XCTAssertGreaterThanOrEqual(statuses, 4)
    }

    func testStatusRejectsBadData() {
        XCTAssertNil(BadgeStatus(data: Data([1, 0, 50])))
        var d = data(fromHex: "010057003930000000ffffffff")
        d[0] = 2
        XCTAssertNil(BadgeStatus(data: d))  // wrong version
        d[0] = 1
        d[1] = 9
        XCTAssertNil(BadgeStatus(data: d))  // unknown mood
    }

    func testParseKey() {
        XCTAssertEqual(BadgeProtocol.parseKey("2B1D4E7A"), key)
        XCTAssertEqual(BadgeProtocol.parseKey(" 0x2b1d4e7a "), key)
        XCTAssertEqual(BadgeProtocol.parseKey("ff"), 0xFF)
        XCTAssertNil(BadgeProtocol.parseKey(""))
        XCTAssertNil(BadgeProtocol.parseKey("123456789"))
        XCTAssertNil(BadgeProtocol.parseKey("XYZ"))
        XCTAssertEqual(BadgeProtocol.keyString(key), "2B1D4E7A")
        XCTAssertEqual(BadgeProtocol.keyString(0xAB), "000000AB")
    }

    func testSyncCommands() {
        var s = HungerSettings()
        s.mealHours = 3
        let d = HungerDecision(mood: .fed, secondsUntilHangry: 5400, hangryAt: at(90), reason: "")
        let cmds = BadgeSync.commands(for: d, settings: s, key: key)
        XCTAssertEqual(cmds.map(hex), [
            hex(BadgeProtocol.command(.setButtonWindow, key: key, arg: 10_800)),
            hex(BadgeProtocol.command(.setFedFor, key: key, arg: 5400)),
        ])
        let h = HungerDecision(mood: .hangry, secondsUntilHangry: 0, hangryAt: nil, reason: "")
        XCTAssertEqual(hex(BadgeSync.commands(for: h, settings: s, key: key)[1]), "01017a4e1d2b00000000")
    }
}

final class EngineTests: XCTestCase {
    let settings = HungerSettings()

    func decide(now: Date, meal: Meal?, kcal: Double = 0, glucose: [GlucoseReading] = [],
                override: MoodOverride? = nil, settings: HungerSettings? = nil) -> HungerDecision {
        HungerEngine.decide(now: now, lastMeal: meal, activeKcalSinceMeal: kcal, glucose: glucose,
                            override: override, settings: settings ?? self.settings)
    }

    func testNoMealIsHangry() {
        let d = decide(now: t0, meal: nil)
        XCTAssertEqual(d.mood, .hangry)
        XCTAssertEqual(d.secondsUntilHangry, 0)
        XCTAssertNil(d.hangryAt)
    }

    func testMealWindows() {
        let meal = Meal(date: t0, size: .meal, source: .watch)
        let d = decide(now: at(60), meal: meal)
        XCTAssertEqual(d.mood, .fed)
        XCTAssertEqual(d.secondsUntilHangry, 3 * 3600)
        XCTAssertEqual(d.hangryAt, at(240))
        XCTAssertEqual(d.reason, "Had a meal 1 h 00 min ago")
        XCTAssertEqual(decide(now: at(240), meal: meal).mood, .hangry)
        XCTAssertEqual(decide(now: at(239.99), meal: meal).mood, .fed)

        let snack = Meal(date: t0, size: .snack, source: .watch)
        XCTAssertEqual(decide(now: at(0), meal: snack).secondsUntilHangry, 2 * 3600)
        let feast = Meal(date: t0, size: .feast, source: .watch)
        XCTAssertEqual(decide(now: at(0), meal: feast).secondsUntilHangry, 330 * 60)
    }

    func testFutureMealDoesNotBreak() {
        let meal = Meal(date: at(5), size: .meal, source: .watch)
        let d = decide(now: t0, meal: meal)
        XCTAssertEqual(d.mood, .fed)
        XCTAssertEqual(d.secondsUntilHangry, 245 * 60)
    }

    func testActivityShortensWindow() {
        let meal = Meal(date: t0, size: .meal, source: .watch)
        // 2 h after meal, 400 kcal active. Baseline 30 kcal/h -> 60. Extra 340.
        // 340 / 100 * 15 min = 51 min shorter. Window 240 -> 189 min.
        let d = decide(now: at(120), meal: meal, kcal: 400)
        XCTAssertEqual(d.hangryAt, at(189))
        // Normal movement (below baseline) changes nothing.
        XCTAssertEqual(decide(now: at(120), meal: meal, kcal: 50).hangryAt, at(240))
        // Cap: never more than half the window.
        XCTAssertEqual(decide(now: at(60), meal: meal, kcal: 5000).hangryAt, at(120))
        XCTAssertEqual(decide(now: at(130), meal: meal, kcal: 5000).mood, .hangry)
        // Off switch.
        var s = settings
        s.activityEnabled = false
        XCTAssertEqual(decide(now: at(120), meal: meal, kcal: 400, settings: s).hangryAt, at(240))
        // Bad input is ignored.
        XCTAssertEqual(decide(now: at(120), meal: meal, kcal: .nan).hangryAt, at(240))
    }

    func testGlucose() {
        let meal = Meal(date: t0, size: .feast, source: .watch)
        let now = at(120)
        // Low and fresh -> hangry.
        let low = [GlucoseReading(date: at(115), mgdl: 65)]
        let d = decide(now: now, meal: meal, glucose: low)
        XCTAssertEqual(d.mood, .hangry)
        XCTAssertEqual(d.reason, "Glucose low (65 mg/dL)")
        // Low but stale (older than 20 min) -> ignored.
        XCTAssertEqual(decide(now: now, meal: meal, glucose: [GlucoseReading(date: at(95), mgdl: 60)]).mood, .fed)
        // Falling fast below the floor -> hangry. 110 -> 85 in 15 min = -1.67/min.
        let falling = [GlucoseReading(date: at(100), mgdl: 110), GlucoseReading(date: at(105), mgdl: 104),
                       GlucoseReading(date: at(115), mgdl: 85)]
        XCTAssertEqual(decide(now: now, meal: meal, glucose: falling).reason, "Glucose falling fast (85 mg/dL)")
        // Falling slowly -> fed.
        let slow = [GlucoseReading(date: at(100), mgdl: 92), GlucoseReading(date: at(115), mgdl: 85)]
        XCTAssertEqual(decide(now: now, meal: meal, glucose: slow).mood, .fed)
        // Falling fast but above floor -> fed.
        let high = [GlucoseReading(date: at(100), mgdl: 160), GlucoseReading(date: at(115), mgdl: 120)]
        XCTAssertEqual(decide(now: now, meal: meal, glucose: high).mood, .fed)
        // Just ate (grace period) -> glucose ignored.
        let justAte = Meal(date: at(100), size: .meal, source: .watch)
        XCTAssertEqual(decide(now: now, meal: justAte, glucose: low).mood, .fed)
        // Disabled.
        var s = settings
        s.glucoseEnabled = false
        XCTAssertEqual(decide(now: now, meal: meal, glucose: low, settings: s).mood, .fed)
    }

    func testOverrides() {
        let meal = Meal(date: t0, size: .meal, source: .watch)
        // Hangry override after the meal wins.
        let o = MoodOverride(mood: .hangry, createdAt: at(30), until: nil)
        XCTAssertEqual(decide(now: at(60), meal: meal, override: o).mood, .hangry)
        // A meal after the override clears it.
        let later = Meal(date: at(45), size: .meal, source: .watch)
        XCTAssertEqual(decide(now: at(60), meal: later, override: o).mood, .fed)
        // Fed override: until the later of its end and the meal's end.
        let f = MoodOverride(mood: .fed, createdAt: at(230), until: at(290))
        let d = decide(now: at(250), meal: meal, override: f)
        XCTAssertEqual(d.mood, .fed)
        XCTAssertEqual(d.hangryAt, at(290))
        let early = MoodOverride(mood: .fed, createdAt: at(10), until: at(70))
        XCTAssertEqual(decide(now: at(20), meal: meal, override: early).hangryAt, at(240))
        // Expired fed override -> normal rules.
        XCTAssertEqual(decide(now: at(300), meal: meal, override: f).mood, .hangry)
        // Fed override beats low glucose.
        let low = [GlucoseReading(date: at(248), mgdl: 60)]
        XCTAssertEqual(decide(now: at(250), meal: meal, glucose: low, override: f).mood, .fed)
        // Fed override with no meal.
        let noMeal = MoodOverride(mood: .fed, createdAt: t0, until: at(60))
        XCTAssertEqual(decide(now: t0, meal: nil, override: noMeal).secondsUntilHangry, 3600)
    }

    func testSecondsAreClamped() {
        let f = MoodOverride(mood: .fed, createdAt: t0, until: at(60 * 48))
        XCTAssertEqual(decide(now: t0, meal: nil, override: f).secondsUntilHangry, BadgeProtocol.maxFedSeconds)
        let meal = Meal(date: t0, size: .meal, source: .watch)
        XCTAssertEqual(decide(now: at(239.999), meal: meal).secondsUntilHangry, 1)
    }

    func testSettingsAreSanitized() {
        var s = HungerSettings()
        s.mealHours = 100
        s.snackHours = -3
        s.glucoseLowMgdl = .infinity
        let c = s.sanitized()
        XCTAssertEqual(c.mealHours, 12)
        XCTAssertEqual(c.snackHours, 0.5)
        XCTAssertEqual(c.glucoseLowMgdl, 40)
    }

    func testFormatDuration() {
        XCTAssertEqual(HungerEngine.formatDuration(0), "0 min")
        XCTAssertEqual(HungerEngine.formatDuration(59 * 60 + 59), "59 min")
        XCTAssertEqual(HungerEngine.formatDuration(4 * 3600 + 5 * 60), "4 h 05 min")
        XCTAssertEqual(HungerEngine.formatDuration(-5), "0 min")
    }
}

final class DetectorAndImporterTests: XCTestCase {
    func testMealDetectorGroupsAndSizes() {
        let s = HungerSettings()
        let entries = [FoodEntry(date: at(0), kcal: 200), FoodEntry(date: at(10), kcal: 250),
                       FoodEntry(date: at(200), kcal: 100),  // small, alone: not a meal
                       FoodEntry(date: at(300), kcal: 900)]
        let m = MealDetector.newestMeal(from: entries, lastMealDate: nil, settings: s)
        XCTAssertEqual(m, Meal(date: at(300), size: .feast, source: .healthLog))
        let first = MealDetector.newestMeal(from: Array(entries.prefix(2)), lastMealDate: nil, settings: s)
        XCTAssertEqual(first, Meal(date: at(0), size: .meal, source: .healthLog))  // 450 kcal
        let snack = MealDetector.newestMeal(from: [FoodEntry(date: at(0), kcal: 180)], lastMealDate: nil, settings: s)
        XCTAssertEqual(snack?.size, .snack)
        // Same meal already logged on the watch (within 60 min) -> nil.
        XCTAssertNil(MealDetector.newestMeal(from: [FoodEntry(date: at(300), kcal: 900)],
                                             lastMealDate: at(280), settings: s))
        XCTAssertNotNil(MealDetector.newestMeal(from: [FoodEntry(date: at(300), kcal: 900)],
                                                lastMealDate: at(200), settings: s))
        var off = s
        off.healthLogMealsEnabled = false
        XCTAssertNil(MealDetector.newestMeal(from: entries, lastMealDate: nil, settings: off))
    }

    func status(_ event: UInt8, secondsAgo: UInt32) -> BadgeStatus {
        var b: [UInt8] = [1, 0, 80, 0, 0, 0, 0, 0, event]
        b += [UInt8(secondsAgo & 0xFF), UInt8((secondsAgo >> 8) & 0xFF),
              UInt8((secondsAgo >> 16) & 0xFF), UInt8(secondsAgo >> 24)]
        return BadgeStatus(data: Data(b))!
    }

    func testImporter() {
        let now = at(100)
        // Meal pressed 10 min ago, last meal long ago -> import.
        let oldMeal = Meal(date: t0, size: .meal, source: .watch)
        XCTAssertEqual(BadgeEventImporter.action(for: status(1, secondsAgo: 600), now: now, lastMeal: oldMeal, override: nil),
                       .meal(at(90)))
        // Already imported (same time within 2 min) -> none.
        let imported = Meal(date: at(90.5), size: .meal, source: .badgeButton)
        XCTAssertEqual(BadgeEventImporter.action(for: status(1, secondsAgo: 600), now: now, lastMeal: imported, override: nil), .none)
        // Hangry press 5 min ago -> import.
        XCTAssertEqual(BadgeEventImporter.action(for: status(2, secondsAgo: 300), now: now, lastMeal: oldMeal, override: nil),
                       .hangry(at(95)))
        // Already imported -> none.
        let o = MoodOverride(mood: .hangry, createdAt: at(95), until: nil)
        XCTAssertEqual(BadgeEventImporter.action(for: status(2, secondsAgo: 300), now: now, lastMeal: oldMeal, override: o), .none)
        // A meal after the hangry press -> none.
        let afterMeal = Meal(date: at(97), size: .meal, source: .watch)
        XCTAssertEqual(BadgeEventImporter.action(for: status(2, secondsAgo: 300), now: now, lastMeal: afterMeal, override: nil), .none)
        // No event -> none.
        XCTAssertEqual(BadgeEventImporter.action(for: status(0, secondsAgo: 0xFFFF_FFFF), now: now, lastMeal: nil, override: nil), .none)
    }
}

final class PersonalizerTests: XCTestCase {
    func meal(_ m: Double, _ size: MealSize = .meal) -> LabelEvent {
        LabelEvent(date: at(m), kind: .meal, mealSize: size, source: .watch)
    }
    func hangry(_ m: Double, predicted: Double? = nil) -> LabelEvent {
        LabelEvent(date: at(m), kind: .hangry, source: .watch, predictedHangryAt: predicted.map(at))
    }

    func testIntervals() {
        let day = 24.0 * 60
        let events = [meal(0), hangry(180),               // 3 h
                      meal(day), hangry(day + 150),       // 2.5 h
                      meal(2 * day, .snack), hangry(2 * day + 100),  // snack, not counted for meal
                      meal(3 * day), hangry(3 * day + 10),           // 10 min: too short, dropped
                      hangry(3 * day + 200),                         // no open meal
                      meal(4 * day), LabelEvent(date: at(4 * day + 60), kind: .notHungry, source: .watch),
                      hangry(4 * day + 210)]              // 3.5 h
        XCTAssertEqual(Personalizer.intervals(for: .meal, in: events), [3, 2.5, 3.5])
        XCTAssertEqual(Personalizer.intervals(for: .snack, in: events).count, 1)
    }

    func testLearnedWindowBlends() {
        let s = HungerSettings()  // meal default 4 h
        let two = [meal(0), hangry(120), meal(1000), hangry(1120)]
        let w2 = Personalizer.learnedWindow(for: .meal, events: two, defaults: s)
        XCTAssertEqual(w2.hours, 4)  // fewer than 3 samples: default
        XCTAssertEqual(w2.samples, 2)

        // 5 samples of 2 h -> w = 0.5 -> 3 h.
        var five: [LabelEvent] = []
        for i in 0..<5 { five += [meal(Double(i) * 1000), hangry(Double(i) * 1000 + 120)] }
        let w5 = Personalizer.learnedWindow(for: .meal, events: five, defaults: s)
        XCTAssertEqual(w5.samples, 5)
        XCTAssertEqual(w5.observedMedianHours, 2)
        XCTAssertEqual(w5.hours, 3, accuracy: 1e-9)
        XCTAssertEqual(Personalizer.personalized(s, events: five).mealHours, 3, accuracy: 1e-9)
        XCTAssertEqual(Personalizer.personalized(s, events: five).snackHours, 2)
    }

    func testAccuracy() {
        let events = [hangry(100, predicted: 110), hangry(200, predicted: 140), hangry(300, predicted: 300),
                      hangry(400)]  // no prediction: not counted
        let r = Personalizer.accuracy(of: events)
        XCTAssertEqual(r.samples, 3)
        XCTAssertEqual(r.medianAbsErrorMinutes, 10)
        XCTAssertEqual(r.within30MinShare!, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertNil(Personalizer.accuracy(of: []).medianAbsErrorMinutes)
    }

    func testCsv() {
        let snap = LabelSnapshot(heartRateBpm: 72, hrvSdnnMs: 41.25, activeKcalSinceMeal: 120)
        let events = [LabelEvent(date: t0, kind: .meal, mealSize: .snack, source: .badgeButton, snapshot: snap)]
        let lines = Personalizer.csv(events).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("time,kind,meal_size,source"))
        XCTAssertEqual(lines[1].split(separator: ",", omittingEmptySubsequences: false).count, 10)
        XCTAssertTrue(lines[1].contains(",meal,snack,badgeButton,,72.0,41.2,,120.0,"))
    }

    func testSharedStateMoodAt() {
        let s = SharedState(mood: .fed, hangryAt: at(60), reason: "", updatedAt: t0)
        XCTAssertEqual(s.mood(at: at(59)), .fed)
        XCTAssertEqual(s.mood(at: at(60)), .hangry)
        XCTAssertEqual(SharedState(mood: .hangry, hangryAt: nil, reason: "", updatedAt: t0).mood(at: t0), .hangry)
    }
}
