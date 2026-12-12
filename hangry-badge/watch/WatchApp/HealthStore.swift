// HealthStore.swift - Reads the Apple Health values the hunger engine uses.
//
// Read only. The app writes nothing to Apple Health.
// Every query returns plain values (Double, Date, small structs).
// When data is missing or access is denied, the result is empty or nil.

import Foundation
import HealthKit

final class HealthStore {
    private let store = HKHealthStore()

    private let activeEnergy = HKQuantityType(.activeEnergyBurned)
    private let glucose = HKQuantityType(.bloodGlucose)
    private let dietaryEnergy = HKQuantityType(.dietaryEnergyConsumed)
    private let heartRate = HKQuantityType(.heartRate)
    private let hrv = HKQuantityType(.heartRateVariabilitySDNN)
    private let restingHeartRate = HKQuantityType(.restingHeartRate)

    private let mgdl = HKUnit(from: "mg/dL")
    private let bpm = HKUnit.count().unitDivided(by: .minute())
    private let ms = HKUnit.secondUnit(with: .milli)

    private struct TimedValue {
        let date: Date
        let value: Double
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Shows the Health permission sheet the first time. Safe to call again.
    func requestAuthorization() async {
        guard isAvailable else { return }
        let read: Set<HKObjectType> = [activeEnergy, glucose, dietaryEnergy, heartRate, hrv, restingHeartRate]
        do {
            try await store.requestAuthorization(toShare: [], read: read)
        } catch {
            print("HealthKit authorization failed: \(error.localizedDescription)")
        }
    }

    /// Active energy (kcal) between two times. 0 when there is no data.
    func activeKcal(from start: Date, to end: Date) async -> Double {
        guard isAvailable, start < end else { return 0 }
        return await withCheckedContinuation { (cont: CheckedContinuation<Double, Never>) in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKStatisticsQuery(quantityType: activeEnergy,
                                          quantitySamplePredicate: predicate,
                                          options: .cumulativeSum) { _, statistics, _ in
                cont.resume(returning: statistics?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0)
            }
            store.execute(query)
        }
    }

    /// CGM glucose readings since `start`, oldest first.
    func glucoseReadings(since start: Date) async -> [GlucoseReading] {
        await values(glucose, unit: mgdl, since: start, limit: HKObjectQueryNoLimit, newestFirst: false)
            .map { GlucoseReading(date: $0.date, mgdl: $0.value) }
    }

    /// Food logged by other apps (dietary energy), oldest first.
    func foodEntries(since start: Date) async -> [FoodEntry] {
        await values(dietaryEnergy, unit: .kilocalorie(), since: start, limit: HKObjectQueryNoLimit, newestFirst: false)
            .map { FoodEntry(date: $0.date, kcal: $0.value) }
    }

    /// Health values at the time of a label press, for the data log.
    func snapshot(mealDate: Date?, now: Date = Date()) async -> LabelSnapshot {
        var snap = LabelSnapshot()
        snap.heartRateBpm = await latest(heartRate, unit: bpm, maxAge: 30 * 60, now: now)
        snap.hrvSdnnMs = await latest(hrv, unit: ms, maxAge: 24 * 3600, now: now)
        snap.restingHeartRateBpm = await latest(restingHeartRate, unit: bpm, maxAge: 48 * 3600, now: now)
        snap.glucoseMgdl = await latest(glucose, unit: mgdl, maxAge: 20 * 60, now: now)
        if let mealDate {
            snap.activeKcalSinceMeal = await activeKcal(from: mealDate, to: now)
        }
        return snap
    }

    // MARK: Private

    private func latest(_ type: HKQuantityType, unit: HKUnit, maxAge: TimeInterval, now: Date) async -> Double? {
        await values(type, unit: unit, since: now.addingTimeInterval(-maxAge), limit: 1, newestFirst: true)
            .first?.value
    }

    private func values(_ type: HKQuantityType, unit: HKUnit, since start: Date, limit: Int,
                        newestFirst: Bool) async -> [TimedValue] {
        guard isAvailable else { return [] }
        return await withCheckedContinuation { (cont: CheckedContinuation<[TimedValue], Never>) in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: !newestFirst)
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit,
                                      sortDescriptors: [sort]) { _, samples, _ in
                let result = (samples as? [HKQuantitySample] ?? []).compactMap { s -> TimedValue? in
                    guard s.quantity.is(compatibleWith: unit) else { return nil }
                    return TimedValue(date: s.endDate, value: s.quantity.doubleValue(for: unit))
                }
                cont.resume(returning: result)
            }
            store.execute(query)
        }
    }
}
