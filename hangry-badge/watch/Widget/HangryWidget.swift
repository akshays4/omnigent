// HangryWidget.swift - Watch complication. Shows the mood and flips to
// HANGRY at the right time by itself (two timeline entries).
//
// Widget target needs these files: this one, Shared/SharedState.swift and
// Shared/BadgeProtocol.swift (for Mood). See docs/BUILD.md step 5.

import SwiftUI
import WidgetKit

struct HangryEntry: TimelineEntry {
    let date: Date
    let mood: Mood
    let hangryAt: Date?
}

struct HangryProvider: TimelineProvider {
    func placeholder(in context: Context) -> HangryEntry {
        HangryEntry(date: Date(), mood: .fed, hangryAt: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (HangryEntry) -> Void) {
        let now = Date()
        let state = SharedState.load()
        completion(HangryEntry(date: now, mood: state?.mood(at: now) ?? .fed, hangryAt: state?.hangryAt))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HangryEntry>) -> Void) {
        let now = Date()
        guard let state = SharedState.load() else {
            completion(Timeline(entries: [HangryEntry(date: now, mood: .hangry, hangryAt: nil)], policy: .never))
            return
        }
        var entries = [HangryEntry(date: now, mood: state.mood(at: now), hangryAt: state.hangryAt)]
        if state.mood == .fed, let at = state.hangryAt, at > now {
            entries.append(HangryEntry(date: at, mood: .hangry, hangryAt: nil))
        }
        // The app reloads the timeline each time the state changes.
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct HangryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HangryEntry

    private var emoji: String { entry.mood == .hangry ? "😠" : "😊" }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(entry.mood == .hangry ? "😠 Hangry" : "😊 Well fed")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text(entry.mood == .hangry ? "😠 HANGRY" : "😊 WELL FED").font(.headline)
                if entry.mood == .fed, let at = entry.hangryAt {
                    Text("until \(at.formatted(date: .omitted, time: .shortened))").font(.caption)
                }
            }
        default:
            Text(emoji).font(.title2)
        }
    }
}

@main
struct HangryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HangryWidget", provider: HangryProvider()) { entry in
            HangryWidgetView(entry: entry)
                .containerBackground(Color.clear, for: .widget)
        }
        .configurationDisplayName("Hangry")
        .description("Shows hangry or well fed.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}
