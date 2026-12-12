// SettingsView.swift - Tuning, badge pairing and the data log.

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var badge: BadgeLink
    @State private var keyText = ""
    @State private var keyError = false
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section("Fed time (before learning)") {
                hoursStepper("Snack", $model.settings.snackHours)
                hoursStepper("Meal", $model.settings.mealHours)
                hoursStepper("Big meal", $model.settings.feastHours)
                Toggle("Learn from presses", isOn: $model.settings.learningEnabled)
            }

            Section("Exercise") {
                Toggle("Use active energy", isOn: $model.settings.activityEnabled)
                Stepper(value: $model.settings.activityMinutesPer100Kcal, in: 0...60, step: 5) {
                    Text("−\(Int(model.settings.activityMinutesPer100Kcal)) min per 100 kcal")
                }
            }

            Section("Glucose (CGM)") {
                Toggle("Use glucose", isOn: $model.settings.glucoseEnabled)
                Stepper(value: $model.settings.glucoseLowMgdl, in: 50...100, step: 5) {
                    Text("Low below \(Int(model.settings.glucoseLowMgdl)) mg/dL (\(String(format: "%.1f", model.settings.glucoseLowMgdl / 18)) mmol/L)")
                }
                Text("Only readings less than 20 min old count. Dexcom G7 sends data to Apple Health 3 h late, so it cannot help live.")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            Section("Food log") {
                Toggle("Meals from Apple Health", isOn: $model.settings.healthLogMealsEnabled)
            }

            Section("Badge") {
                TextField("Key (8 hex digits)", text: $keyText)
                    .onSubmit(applyKey)
                if keyError {
                    Text("Use 1 to 8 hex digits, e.g. 2B1D4E7A").foregroundStyle(.red).font(.caption2)
                }
                Button("Find new badge") {
                    badge.forgetBadge()
                    Task { await model.refresh() }
                }
            }

            Section("Data log") {
                ShareLink("Share log (CSV)", item: model.csvLog)
                Button("Delete label history", role: .destructive) { confirmClear = true }
            }
        }
        .navigationTitle("Settings")
        .onAppear { keyText = BadgeProtocol.keyString(model.badgeKey) }
        .onDisappear { Task { await model.refresh() } }
        .confirmationDialog("Delete all labels? Learning starts again.", isPresented: $confirmClear) {
            Button("Delete", role: .destructive) { model.clearLabelHistory() }
        }
    }

    private func hoursStepper(_ title: String, _ value: Binding<Double>) -> some View {
        Stepper(value: value, in: 0.5...12, step: 0.5) {
            Text("\(title): \(String(format: "%.1f", value.wrappedValue)) h")
        }
    }

    private func applyKey() {
        if let key = BadgeProtocol.parseKey(keyText) {
            model.badgeKey = key
            keyText = BadgeProtocol.keyString(key)
            keyError = false
            Task { await model.refresh() }
        } else {
            keyError = true
        }
    }
}
