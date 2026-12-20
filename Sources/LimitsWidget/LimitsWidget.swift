import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot
}

private struct Provider: TimelineProvider {
    private var ru: Bool { Locale.preferredLanguages.first?.hasPrefix("ru") ?? false }

    func placeholder(in context: Context) -> Entry {
        let now = Date()
        let section = UsageSection(id: "example", name: "Codex", login: "example@example.com", plan: "Plus",
            limits: [UsageLimit(minutes: 300, used: 40, reset: now.addingTimeInterval(3600)),
                     UsageLimit(minutes: 10080, used: 70, reset: now.addingTimeInterval(86400))], updated: now)
        let claude = UsageSection(id: "example-claude", name: "Claude", login: "sam@example.com", plan: "Pro",
            limits: [UsageLimit(minutes: 300, used: 91, reset: now.addingTimeInterval(2400)),
                     UsageLimit(minutes: 10080, used: 43, reset: now.addingTimeInterval(172800))], updated: now)
        return Entry(date: now, snapshot: UsageSnapshot(ru: ru, sections: [section, claude]))
    }

    private func snapshot() -> UsageSnapshot {
        // У расширения собственный контейнер. Разрешено только чтение одного
        // JSON в Application Support пользователя (см. Widget.entitlements).
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            let url = URL(fileURLWithPath: String(cString: home)).appendingPathComponent(UsageSnapshot.relativePath)
            if let value = UsageSnapshot.read(from: url) { return value }
        }
        return UsageSnapshot(ru: ru, sections: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: Date(), snapshot: snapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let data = snapshot(), now = Date()
        // Время устаревания и сброса известно заранее. Получить новую квоту
        // способен только провайдер, поэтому сброс сам не рисует 100%.
        var dates: Set<Date> = [now]
        for section in data.sections {
            if let expiry = section.updated?.addingTimeInterval(181), expiry > now { dates.insert(expiry) }
            for reset in section.limits.compactMap(\.reset) where reset > now { dates.insert(reset) }
        }
        let entries = dates.sorted().map { Entry(date: $0, snapshot: data) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(900))))
    }
}

private struct LimitsView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    private var content: some View {
        UsageWidgetView(snapshot: entry.snapshot, now: entry.date, medium: family == .systemMedium)
            .widgetURL(UsageSnapshot.settings)
    }

    var body: some View {
        if #available(macOSApplicationExtension 14.0, *) {
            content.containerBackground(.background, for: .widget)
        } else {
            content
        }
    }
}

@main
struct LimitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: UsageSnapshot.kind, provider: Provider()) { entry in
            LimitsView(entry: entry)
        }
        .configurationDisplayName("Usage")
        .description("Check your account limits and reset times.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
