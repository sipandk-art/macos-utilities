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
    let possible: Bool
}

/// Сравниваем только фактические замеры одного периода в заданном интервале.
struct UsageTracker {
    private struct Sample {
        let time: Date
        let limit: UsageLimit
    }
    private var samples: [Sample] = []
    private var lastSpike: Date?
    private var lastWasPossible = false

    mutating func record(_ limit: UsageLimit, at now: Date, integerOnly: Bool,
                         preferences p: UsagePreferences) -> UsageEvent? {
        guard p.notifications, !limit.isExpired(at: now) else { return nil }
        guard let previous = samples.last else {
            samples = [Sample(time: now, limit: limit)]
            return nil
        }
        guard now > previous.time else { return nil }
        let newPeriod = previous.limit.reset != limit.reset || previous.limit.minutes != limit.minutes
        let changed = p.changes && previous.limit.level != limit.level
        let span = TimeInterval(p.interval * 60)
        if newPeriod || previous.limit.used > limit.used || now.timeIntervalSince(previous.time) > span {
            samples.removeAll()
            lastSpike = nil
        }
        samples.removeAll { now.timeIntervalSince($0.time) > span }
        samples.append(Sample(time: now, limit: limit))

        var increase: Double?
        var seconds: TimeInterval = 0
        var possible = false
        if p.spikes, let first = samples.first, limit.used > previous.limit.used {
            let delta = limit.used - first.limit.used
            // С целочисленной шкалой 47 → 48 может быть просто переходом
            // через границу округления. Второй шаг уже подтверждает расход.
            let uncertain = integerOnly && delta < Double(p.threshold + 1)
            let cooledDown = lastSpike.map { now.timeIntervalSince($0) >= span } ?? true
            if delta + 1e-8 >= Double(p.threshold), cooledDown || (lastWasPossible && !uncertain) {
                increase = delta
                seconds = now.timeIntervalSince(first.time)
                possible = uncertain
                lastSpike = now
                lastWasPossible = possible
            }
        }
        guard changed || increase != nil else { return nil }
        return UsageEvent(level: changed ? limit.level : nil, increase: increase,
                          seconds: seconds, possible: possible)
    }
}
