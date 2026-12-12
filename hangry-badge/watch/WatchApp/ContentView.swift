// ContentView.swift - Main watch screen.

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var badge: BadgeLink

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    moodHeader
                    mealButtons
                    labelButtons
                    badgeLine
                    learningLine
                    NavigationLink("Settings") { SettingsView() }
                }
                .padding(.horizontal, 2)
            }
            .navigationTitle("Hangry")
        }
    }

    private var moodHeader: some View {
        VStack(spacing: 2) {
            Text(model.decision.mood == .hangry ? "😠 HANGRY" : "😊 WELL FED")
                .font(.title3.bold())
                .foregroundStyle(model.decision.mood == .hangry ? Color.red : Color.green)
            if model.decision.mood == .fed, let at = model.decision.hangryAt {
                Text("Hangry at \(at.formatted(date: .omitted, time: .shortened))")
                    .font(.footnote)
            }
            Text(model.decision.reason)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var mealButtons: some View {
        VStack(spacing: 4) {
            Text("I ate…").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Button("🍪") { model.logMeal(.snack) }.accessibilityLabel("Ate a snack")
                Button("🍝") { model.logMeal(.meal) }.accessibilityLabel("Ate a meal")
                Button("🍱") { model.logMeal(.feast) }.accessibilityLabel("Ate a big meal")
            }
            .font(.title3)
        }
    }

    private var labelButtons: some View {
        VStack(spacing: 4) {
            Button("😠 I'm hangry") { model.setHangryNow() }
                .tint(.red)
            Button("🙂 Not hungry (+1 h)") { model.notHungry() }
        }
    }

    private var badgeLine: some View {
        VStack(spacing: 1) {
            Text("Badge: \(badge.state.rawValue)")
            if let s = badge.status {
                if let pct = s.batteryPercent {
                    Text("Battery \(pct)%")
                }
                if s.lastResult == .badKey {
                    Text("Wrong badge key. Check Settings.").foregroundStyle(.red)
                }
            }
            if badge.lastSyncOK == false {
                Text("Last sync failed. It retries later.").foregroundStyle(.orange)
            }
        }
        .font(.caption2)
    }

    private var learningLine: some View {
        let meal = model.learnedWindow(for: .meal)
        let acc = model.accuracy
        return VStack(spacing: 1) {
            Text("Meal window: \(HungerEngine.formatDuration(model.effectiveSettings.mealHours * 3600))")
            Text("Learned from \(meal.samples) hangry press\(meal.samples == 1 ? "" : "es")")
            if let err = acc.medianAbsErrorMinutes, let share = acc.within30MinShare {
                Text("Accuracy: ±\(Int(err.rounded())) min, \(Int((share * 100).rounded()))% within 30 min (\(acc.samples))")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
}
