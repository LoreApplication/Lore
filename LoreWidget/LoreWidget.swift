import WidgetKit
import SwiftUI
import LoreCore

// Lore on the Home Screen: a night you loved, a new one each day, or your plan the day before it and
// the day of. What to show is LoreCore's (HomeWidget.swift) and the picture is
// LoreApp/Views/HomeWidgetView.swift, which this target builds too. This file only hands them to
// WidgetKit. It reads the app's file in the App Group and nothing else: no network, no session.

@main
struct LoreNightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshotStore.kind, provider: NightProvider()) { entry in
            NightWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Your nights")
        .description("A night you loved, over its own sky. A plan shows the day before and the day of.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NightEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
}

struct NightProvider: TimelineProvider {
    private var saved: WidgetSnapshot? {
        WidgetSnapshotStore(folder: FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: ClipHandoff.appGroup)).read()
    }

    func placeholder(in context: Context) -> NightEntry { NightEntry(date: Date(), content: .quiet) }

    func getSnapshot(in context: Context, completion: @escaping (NightEntry) -> Void) {
        let now = Date()
        var content = WidgetContent.at(now, in: saved, calendar: .current)
        // The gallery, before there's a night of theirs to show.
        if context.isPreview, content == .quiet { content = .at(now, in: .example, calendar: .current) }
        completion(NightEntry(date: now, content: content))
    }

    /// A week at a time. The app asks for a new one when something changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NightEntry>) -> Void) {
        let snapshot = saved
        let entries = WidgetContent.changes(from: Date(), in: snapshot, calendar: .current)
            .map { NightEntry(date: $0, content: .at($0, in: snapshot, calendar: .current)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct NightWidgetEntryView: View {
    let entry: NightEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        HomeWidgetView(content: entry.content, now: entry.date, wide: family == .systemMedium)
            .containerBackground(for: .widget) { HomeWidgetSky(content: entry.content) }
            .widgetURL(entry.content.url)
    }
}
