import Foundation

/// Принимает документ statusLine Claude Code, сохраняет только лимиты.
struct ClaudeSample: Codable {
    struct Window: Codable {
        let used_percentage: Double
        let resets_at: Double?
    }
    struct Limits: Codable {
        let five_hour: Window?
        let seven_day: Window?
    }
    private struct Input: Decodable { let rate_limits: Limits? }

    let limits: Limits
    let received: Date

    static func parse(_ data: Data, at date: Date) throws -> Self? {
        guard let limits = try JSONDecoder().decode(Input.self, from: data).rate_limits,
              limits.five_hour != nil || limits.seven_day != nil else { return nil }
        return Self(limits: limits, received: date)
    }

    var summary: String {
        [(limits.five_hour, "5h"), (limits.seven_day, "7d")].compactMap { window, label in
            guard let window else { return nil }
            return "\(label) \(Int(min(100, max(0, window.used_percentage)).rounded()))%"
        }.joined(separator: " · ")
    }
}
