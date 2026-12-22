import Foundation

struct UsagePreferences: Codable, Equatable {
    var notifications = false
    var changes = true
    var spikes = true
    var threshold = 1
    var interval = 5
}

struct UsageEvent: Equatable {
    let level: UsageLevel?
    let increase: Double?
    let seconds: TimeInterval
}

/// Отдельный экземпляр для каждого аккаунта, сервиса и периода.
struct UsageTracker {
    private struct Sample {
        let time: Date
        let limit: UsageLimit
    }
    private var latest: Sample?
    private var transitions: [Sample] = []
    private var lastSpike: Date?

    mutating func record(_ limit: UsageLimit, at now: Date,
                         preferences p: UsagePreferences) -> UsageEvent? {
        guard p.notifications, !limit.isExpired(at: now) else { return nil }
        let current = Sample(time: now, limit: limit)
        guard let previous = latest else {
            latest = current
            return nil
        }
        guard now > previous.time else { return nil }
        latest = current

        let newPeriod = previous.limit.reset != limit.reset || previous.limit.minutes != limit.minutes
        let changed = p.changes && previous.limit.level != limit.level
        var increase: Double?
        var seconds: TimeInterval = 0
        if newPeriod || limit.used < previous.limit.used || !p.spikes {
            transitions.removeAll()
            lastSpike = nil
        } else if limit.used > previous.limit.used {
            // Повторные замеры одного значения не сдвигают начало отсчёта.
            // Первый рост только задаёт точку отсчёта для следующего.
            let span = TimeInterval(p.interval * 60)
            transitions.removeAll { now.timeIntervalSince($0.time) > span }
            // Для порога в несколько пунктов учитываем несколько переходов.
            // Берём ближайший, от которого уже набрался заданный прирост.
            if lastSpike.map({ now.timeIntervalSince($0) >= span }) ?? true,
               let start = transitions.last(where: { limit.used - $0.limit.used + 1e-8 >= Double(p.threshold) }) {
                increase = limit.used - start.limit.used
                seconds = now.timeIntervalSince(start.time)
                lastSpike = now
            }
            transitions.append(current)
        }
        guard changed || increase != nil else { return nil }
        return UsageEvent(level: changed ? limit.level : nil, increase: increase,
                          seconds: seconds)
    }
}
