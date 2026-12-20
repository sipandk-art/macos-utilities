import Foundation

enum UsageLevel: Equatable {
    case green, orange, red

    init(remaining: Double) {
        self = remaining <= 10 ? .red : remaining <= 30 ? .orange : .green
    }
}

struct UsageLimit: Codable, Equatable {
    let minutes: Int?
    let used: Double
    let reset: Date?

    var remaining: Double { max(0, 100 - used) }
    // Сумма двух подписей всегда равна 100, в том числе на границе .5.
    var displayedUsed: Int { Int(used.rounded()) }
    var displayedRemaining: Int { 100 - displayedUsed }
    var level: UsageLevel { UsageLevel(remaining: Double(displayedRemaining)) }

    func period(_ ru: Bool) -> String {
        switch minutes {
        case 10080: return ru ? "Неделя" : "Week"
        case 1440: return ru ? "День" : "Day"
        case let n? where n % 1440 == 0: return "\(n / 1440)" + (ru ? " д" : " d")
        case let n? where n % 60 == 0: return "\(n / 60)" + (ru ? " ч" : " hr")
        case let n?: return "\(n)" + (ru ? " мин" : " min")
        default: return ru ? "Лимит" : "Limit"
        }
    }

    func resetText(_ ru: Bool, now: Date, numeric: Bool = false) -> String {
        guard let reset else { return "—" }
        let date = DateFormatter()
        date.locale = Locale(identifier: ru ? "ru_RU" : "en_US_POSIX")
        if Calendar.current.isDate(reset, inSameDayAs: now) {
            date.dateFormat = "HH:mm"
        } else if numeric {
            date.dateFormat = ru ? "dd.MM HH:mm" : "MM/dd HH:mm"
        } else {
            date.dateFormat = ru ? "d MMM HH:mm" : "MMM d HH:mm"
        }
        return date.string(from: reset)
    }

    func isExpired(at date: Date) -> Bool { reset.map { $0 <= date } ?? false }
}

struct UsageSection: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let login: String
    let plan: String
    let limits: [UsageLimit]
    let updated: Date?
    var unavailable = false

    func lowestRemaining(at date: Date) -> UsageLimit? {
        limits.filter { !$0.isExpired(at: date) }.min { $0.remaining < $1.remaining }
    }

    func stale(at date: Date) -> Bool {
        guard let updated else { return true }
        return unavailable || date.timeIntervalSince(updated) > 180 || limits.contains { $0.isExpired(at: date) }
    }
}

/// Единственные данные, доступные расширению. Здесь нет профилей CLI, команд и ключей.
struct UsageSnapshot: Codable, Equatable {
    static let kind = "com.sipandk.macosutilities.limits"
    static let settings = URL(string: "macos-utilities://limits/settings")!
    static let refresh = URL(string: "macos-utilities://limits/refresh")!
    static let relativePath = "Library/Application Support/MacOS Utilities/Widget/limits.json"

    let ru: Bool
    var sections: [UsageSection]

    var oldest: Date? { sections.compactMap(\.updated).min() }

    static func read(from file: URL) -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
