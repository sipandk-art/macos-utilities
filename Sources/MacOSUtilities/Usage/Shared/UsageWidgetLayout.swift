import Foundation

/// Размеры в пунктах, без внешних полей и шапки виджета.
struct UsageWidgetLayout {
    static let header: CGFloat = 28
    static let summary: CGFloat = 43
    static let identity: CGFloat = 22
    static let stackedIdentity: CGFloat = 43
    static let detail: CGFloat = 45

    let sections: [UsageSection]
    let hidden: Int
    let compact: Bool
    let stacked: Bool
    let rowGap: CGFloat
    let sectionGap: CGFloat

    init(snapshot: UsageSnapshot, medium: Bool, height: CGFloat, now: Date) {
        let all = snapshot.sections
        let minSectionGap: CGFloat = medium ? 6 : 10
        let minRowGap: CGFloat = 4
        func lines(_ section: UsageSection) -> Int {
            medium ? 0 : max(1, section.limits.count)
        }
        func cost(_ section: UsageSection) -> CGFloat {
            let rows = CGFloat(lines(section))
            return minSectionGap + (medium ? Self.summary : Self.identity + rows * (Self.detail + minRowGap))
        }
        let total = all.reduce(0) { $0 + cost($1) }
        if total <= height {
            sections = all
        } else {
            var space = height
            // Сохраняем секции целиком. В каждом источнике до двух периодов.
            let ranked = all.sorted {
                ($0.lowestRemaining(at: now)?.remaining ?? .infinity) <
                    ($1.lowestRemaining(at: now)?.remaining ?? .infinity)
            }
            sections = ranked.filter { section in
                guard cost(section) <= space else { return false }
                space -= cost(section)
                return true
            }
        }
        hidden = all.count - sections.count
        let count = CGFloat(max(1, sections.count))
        // Если остался один аккаунт, средний размер вмещает заголовок во всю ширину.
        compact = medium && (sections.count > 1 || height < Self.identity + Self.detail + 14)
        if compact {
            stacked = false
            rowGap = 0
            sectionGap = height / count - Self.summary
        } else {
            let rows = medium ? 1 : CGFloat(sections.reduce(0) { $0 + lines($1) })
            let spare = height - rows * (Self.detail + minRowGap)
            stacked = !medium && spare >= count * (Self.stackedIdentity + 24)
            let gaps = spare - count * (stacked ? Self.stackedIdentity : Self.identity)
            let extra = min(8, (gaps - count * minSectionGap) / (count + rows))
            rowGap = minRowGap + extra
            sectionGap = (gaps - rows * extra) / count
        }
    }
}
