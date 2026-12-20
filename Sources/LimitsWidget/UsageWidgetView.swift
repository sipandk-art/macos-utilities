import SwiftUI

struct UsageWidgetView: View {
    let snapshot: UsageSnapshot
    let now: Date
    let medium: Bool
    @Environment(\.colorScheme) private var scheme
    private var ru: Bool { snapshot.ru }
    private var secondaryInk: Color { .primary.opacity(scheme == .dark ? 0.79 : 0.73) }

    var body: some View {
        GeometryReader { geo in
            let side: CGFloat = geo.size.width >= 330 ? 17 : 14
            let top: CGFloat = medium ? (geo.size.height < 155 ? 10 : 12) : (geo.size.height < 320 ? 10 : 14)
            let height = geo.size.height - 2 * top - 2 - UsageWidgetLayout.header
            let layout = UsageWidgetLayout(snapshot: snapshot, medium: medium, height: height, now: now)
            VStack(spacing: 0) {
                header(hidden: layout.hidden)
                if layout.sections.isEmpty {
                    emptyState.frame(maxHeight: .infinity)
                } else {
                    ForEach(layout.sections) { section in
                        if section.id == layout.sections.first?.id {
                            // При одном аккаунте оставляем воздух и под последней строкой.
                            Color.clear.frame(height: layout.sectionGap / 2 + min(5, layout.sectionGap / 2))
                        } else {
                            Divider().frame(height: layout.sectionGap)
                        }
                        if layout.compact {
                            summary(section, width: geo.size.width - 2 * side)
                                .frame(height: UsageWidgetLayout.summary)
                        } else {
                            details(section, layout: layout)
                        }
                    }
                }
            }
            .padding(.horizontal, side)
            .padding(.top, top)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .lineLimit(1)
        .monospacedDigit()
    }

    private var stamp: String {
        guard let date = snapshot.oldest else { return "—" }
        let time = DateFormatter()
        time.locale = Locale(identifier: ru ? "ru_RU" : "en_US_POSIX")
        time.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : (ru ? "dd.MM HH:mm" : "MM/dd HH:mm")
        return time.string(from: date)
    }

    private func header(hidden: Int) -> some View {
        let title = medium ? (ru ? "Меньший остаток" : "Lowest remaining") : (ru ? "Остаток лимитов" : "Remaining limits")
        return HStack(spacing: 7) {
            ViewThatFits(in: .horizontal) {
                Text(title).fixedSize()
                Text(ru ? "Остаток" : "Remaining")
            }
            .font(.system(size: 20, weight: .semibold))
            if hidden > 0 {
                Text(verbatim: "+\(hidden)").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(secondaryInk).fixedSize()
                    .accessibilityLabel(ru ? "Ещё в приложении: \(hidden)" : "More in app: \(hidden)")
            }
            Spacer(minLength: 0)
            if !snapshot.sections.isEmpty {
                Text(verbatim: stamp).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(secondaryInk).fixedSize()
                    .accessibilityLabel((ru ? "Данные на " : "As of ") + stamp)
            }
            Link(destination: UsageSnapshot.refresh) {
                Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
                    .frame(width: 28, height: 28).background(Color.blue.opacity(0.12), in: Circle())
                    .accessibilityLabel(ru ? "Обновить" : "Refresh")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.blue)
        }
        .frame(height: UsageWidgetLayout.header)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.crop.circle.badge.plus").font(.title).foregroundStyle(secondaryInk)
            Text(ru ? "Добавьте аккаунт в разделе «Виджеты»" : "Add an account in Widgets")
                .multilineTextAlignment(.center).lineLimit(2).font(.system(size: 15))
        }
    }

    private func brand(_ section: UsageSection) -> some View {
        let claude = section.name == "Claude"
        let name = Text(verbatim: section.name).font(.system(size: medium ? 16 : 17, weight: .semibold))
        let label = HStack(spacing: 4) {
            name
            if !section.plan.isEmpty {
                Text(verbatim: section.plan).foregroundStyle(secondaryInk).font(.system(size: 14))
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Image(systemName: claude ? "sun.max.fill" : section.name == "Codex" ? "terminal" : "bubble.left.and.bubble.right")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(claude ? Color.orange : .blue)
                    .accessibilityHidden(true)
                label
            }.fixedSize()
            label.fixedSize()
            name.truncationMode(.middle)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: section.name + " " + section.plan))
    }

    private func login(_ section: UsageSection) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: section.login).font(.system(size: 14)).truncationMode(.middle)
                .foregroundStyle(secondaryInk).privacySensitive()
            if section.stale(at: now) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: 14)).foregroundStyle(.orange)
                    .accessibilityLabel(ru ? "Данные устарели" : "Outdated")
            }
        }
    }

    private func summary(_ section: UsageSection, width: CGFloat) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                brand(section)
                login(section)
            }
            .frame(width: width * 0.37, alignment: .leading)
            if let limit = section.lowestRemaining(at: now) {
                limitRow(limit)
            } else {
                missing(section)
            }
        }
    }

    private func details(_ section: UsageSection, layout: UsageWidgetLayout) -> some View {
        let limits = medium ? [section.lowestRemaining(at: now)].compactMap { $0 } : section.limits
        return VStack(spacing: layout.rowGap) {
            if layout.stacked {
                VStack(alignment: .leading, spacing: 3) {
                    brand(section)
                    login(section)
                }
                .frame(maxWidth: .infinity, minHeight: UsageWidgetLayout.stackedIdentity,
                       maxHeight: UsageWidgetLayout.stackedIdentity, alignment: .leading)
            } else {
                HStack(spacing: 6) {
                    brand(section).layoutPriority(1)
                    Spacer(minLength: 0)
                    login(section).frame(minWidth: 86, alignment: .trailing)
                }
                .frame(height: UsageWidgetLayout.identity)
            }
            if limits.isEmpty {
                missing(section).frame(height: UsageWidgetLayout.detail)
            } else {
                ForEach(limits.indices, id: \.self) { i in
                    limitRow(limits[i]).frame(height: UsageWidgetLayout.detail)
                }
            }
        }
    }

    private func missing(_ section: UsageSection) -> some View {
        let unavailable = ru ? "Нет данных" : "No data"
        let pending = ru ? "Ждём обновления" : "Awaiting update"
        return Text(section.limits.isEmpty ? unavailable : pending)
            .font(.system(size: 14)).foregroundStyle(secondaryInk)
            .frame(maxWidth: .infinity, alignment: medium ? .trailing : .leading)
    }

    private func limitRow(_ limit: UsageLimit) -> some View {
        let expired = limit.isExpired(at: now)
        let period = limit.minutes == 300 ? (ru ? "5 часов" : "5 hours") : limit.period(ru)
        let remaining = expired ? "—" : "\(limit.displayedRemaining)%"
        return VStack(spacing: 2) {
            HStack(spacing: medium ? 8 : 10) {
                Text(verbatim: period).font(.system(size: medium ? 15 : 16, weight: .medium))
                    .frame(minWidth: medium ? 0 : 64, alignment: .leading)
                    .layoutPriority(1)
                GeometryReader { geo in
                    Capsule().fill(.primary.opacity(0.13))
                        .overlay(alignment: .leading) {
                            if !expired {
                                Capsule().fill(limit.level.color)
                                    .frame(width: geo.size.width * CGFloat(limit.displayedRemaining) / 100)
                            }
                        }
                }
                .frame(height: 8)
                Text(verbatim: remaining).font(.system(size: medium ? 22 : 24, weight: .bold))
                    .foregroundStyle(expired ? secondaryInk : limit.level.ink(in: scheme))
                    .frame(minWidth: medium ? 0 : 56, alignment: .trailing)
                    .fixedSize()
                    .accessibilityLabel((ru ? "Осталось " : "Remaining ") + remaining)
            }
            HStack(spacing: 0) {
                if !medium {
                    caption(ru ? "Расход" : "Used", expired ? "—" : "\(limit.displayedUsed)%")
                }
                Spacer(minLength: 0)
                caption(ru ? "Сброс" : "Reset", expired ? "—" : limit.resetText(ru, now: now, numeric: true))
            }
        }
    }

    private func caption(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: title).foregroundStyle(secondaryInk)
            Text(verbatim: value).fontWeight(.medium)
        }
        .font(.system(size: 14))
    }
}
