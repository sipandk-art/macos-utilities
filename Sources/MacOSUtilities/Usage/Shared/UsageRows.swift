import SwiftUI

extension UsageLevel {
    var color: Color {
        switch self {
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        }
    }
    func ink(in scheme: ColorScheme) -> Color {
        if scheme == .dark { return color }
        switch self {
        case .green: return Color(red: 0.06, green: 0.43, blue: 0.24)
        case .orange: return Color(red: 0.66, green: 0.31, blue: 0)
        case .red: return Color(red: 0.75, green: 0.14, blue: 0.14)
        }
    }
}

struct UsageColumns: View {
    let ru: Bool
    var limit: UsageLimit?
    var periodTitle: String?
    var now: Date = Date()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            if let limit {
                let expired = limit.isExpired(at: now)
                Text(periodTitle ?? limit.period(ru)).frame(width: 46, alignment: .leading)
                Text(expired ? "—" : "\(limit.displayedUsed)%")
                    .foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                GeometryReader { geo in
                    Capsule().fill(.primary.opacity(0.10))
                        .overlay(alignment: .leading) {
                            if !expired {
                                Capsule().fill(limit.level.color)
                                    .frame(width: geo.size.width * CGFloat(limit.displayedRemaining) / 100)
                            }
                        }
                }
                .frame(height: 6)
                Text(expired ? "—" : "\(limit.displayedRemaining)%")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(expired ? Color.secondary : limit.level.ink(in: scheme))
                    .frame(width: 36, alignment: .trailing)
                Text(expired ? "—" : limit.resetText(ru, now: now))
                    .foregroundStyle(.secondary).frame(width: 83, alignment: .trailing)
            } else {
                Text(ru ? "Период" : "Period").frame(width: 46, alignment: .leading)
                Text(ru ? "Расход" : "Used").frame(width: 42, alignment: .trailing)
                Text(ru ? "Осталось" : "Left").frame(maxWidth: .infinity, alignment: .trailing)
                Text(ru ? "Сброс" : "Reset").frame(width: 83, alignment: .trailing)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .font(.system(size: limit == nil ? 10.5 : 11.5))
        .monospacedDigit()
        .foregroundStyle(limit == nil ? Color.secondary : .primary)
    }
}
