import SwiftUI

extension UsageSection {
    /// Только для таблицы в приложении. Интервал в 30 дней сам по себе
    /// не означает, что квота сбрасывается в конце месяца подписки.
    func settingsPeriod(for limit: UsageLimit, ru: Bool) -> String {
        let fallback = limit.period(ru)
        if let minutes = limit.minutes {
            guard (28 * 1440 ... 31 * 1440).contains(minutes) else { return fallback }
        } else if limits.count != 1 {
            return fallback
        }

        // У одной секции может быть несколько окон. Название и идентификатор
        // квоты относятся ко всей секции, поэтому не меняем подписи коротких окон.
        let key = id.split(separator: "/", maxSplits: 1).last.map(String.init) ?? ""
        let words = (name + " " + key).lowercased().split { !$0.isLetter }
        let monthlyTerms: Set<Substring> = ["month", "monthly", "месяц", "месячный", "месячная",
                                             "ежемесячный", "ежемесячная"]
        guard !monthlyTerms.isDisjoint(with: words) else { return fallback }
        return ru ? "Месяц" : "Month"
    }
}

struct WidgetSettingsView: View {
    @ObservedObject var monitor: UsageMonitor
    @EnvironmentObject private var loc: Localization
    @State private var removing: UsageAccount?
    @State private var claude: URL?

    private var ru: Bool { loc.lang == .ru }

    var body: some View {
        ToolPage(header: PageHeader(
            symbol: Tool.widgets.symbol, tint: Tool.widgets.tint, title: Tool.widgets.title(loc),
            subtitle: loc.t("В Центре уведомлений нажмите «Изменить виджеты» и выберите средний или большой виджет «Лимиты» из MacOS Utilities.",
                            "In Notification Center, click Edit Widgets and choose the medium or large Usage widget from MacOS Utilities.")),
                 script: nil, showScript: .constant(false)) {
            Card { accounts }
            Card { notifications }
            Card { legend }
        }
        .task { await monitor.checkAuthorization() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await monitor.checkAuthorization() }
        }
        .alert(loc.t("Отключить аккаунт?", "Disconnect account?"),
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { account in
            Button(loc.t("Отключить", "Disconnect"), role: .destructive) { monitor.remove(account) }
            Button(loc.t("Отмена", "Cancel"), role: .cancel) {}
        } message: { account in
            Text(account.login + "\n" + loc.t("Аккаунт останется у провайдера. Данные виджета для него будут удалены.",
                                               "Your provider account stays intact. Its widget data will be removed."))
        }
        .alert(loc.t("Подключить Claude Code?", "Connect Claude Code?"),
               isPresented: Binding(get: { claude != nil }, set: { if !$0 { claude = nil } }),
               presenting: claude) { directory in
            Button(loc.t("Подключить", "Connect")) { monitor.connect(UsageAccount(.claude, directory: directory)) }
            Button(loc.t("Отмена", "Cancel"), role: .cancel) {}
        } message: { directory in
            Text(loc.t("В строку состояния Claude Code добавится локальный обработчик. Он сохранит только лимиты и время обновления. Существующая команда продолжит работать. Изменение отменится при отключении аккаунта.",
                       "Adds a local handler to Claude Code’s status line. It saves only limits and timestamps. Your existing command will keep running. Disconnect to undo the change.")
                 + "\n\n" + directory.appendingPathComponent("settings.json").path)
        }
    }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(loc.t("Аккаунты", "Accounts")).fontWeight(.semibold)
                Spacer()
                if !monitor.loading.isEmpty || monitor.connecting {
                    ProgressView().controlSize(.small)
                } else if !monitor.accounts.isEmpty {
                    Button(action: monitor.refreshNow) {
                        Label(loc.t("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                    }
                }
                Menu {
                    Button(loc.t("Codex · текущий аккаунт", "Codex · current account")) {
                        monitor.connect(UsageAccount(.openAI))
                    }
                    Button(loc.t("OpenAI · войти в другой аккаунт…", "OpenAI · sign in to another account…")) {
                        monitor.connect(UsageAccount(.openAI, isolated: true))
                    }
                    Divider()
                    Button(loc.t("Claude Code · текущий аккаунт…", "Claude Code · current account…")) {
                        claude = ClaudeUsage.defaultDirectory
                    }
                    Button(loc.t("Claude Code · выбрать профиль…", "Claude Code · choose profile…")) {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = false
                        panel.showsHiddenFiles = true
                        panel.message = loc.t("Выберите каталог настроек Claude Code (CLAUDE_CONFIG_DIR).",
                                              "Choose the Claude Code settings directory (CLAUDE_CONFIG_DIR).")
                        if panel.runModal() == .OK { claude = panel.url }
                    }
                } label: {
                    Label(loc.t("Добавить", "Add account"), systemImage: "plus")
                }
                .fixedSize()
                .disabled(monitor.connecting)
            }
            if monitor.accounts.isEmpty {
                Text(loc.t("Подключите ChatGPT через Codex или выберите профиль Claude Code. Доступные периоды зависят от тарифа.",
                           "Connect ChatGPT through Codex or choose a Claude Code profile. Available limits depend on your plan."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if monitor.connecting {
                Text(loc.t("Подключение… Если открылся браузер, завершите вход в нём.",
                           "Connecting… If the browser opened, finish signing in there.")).foregroundStyle(.secondary)
            }
            if let date = monitor.nextManualCheck, !monitor.accounts.isEmpty {
                let time = date.formatted(date: .omitted, time: .standard)
                Text(loc.t("Виджету переданы последние данные. Следующая проверка в \(time).",
                           "Sent the latest data to the widget. Next check at \(time)."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let error = monitor.error {
                Label(error.message(ru), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            ForEach(monitor.accounts) { account in
                Divider()
                accountView(account)
            }
            Divider()
            Label(loc.t("Проверка раз в минуту, пока утилита запущена. Claude Code передаёт лимиты во время работы. Виджет обновляет macOS.",
                        "Checked once per minute while the app runs. Claude Code provides limits during use. macOS schedules widget updates."),
                  systemImage: "clock")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func accountView(_ account: UsageAccount) -> some View {
        let sections = monitor.rows(for: account)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(verbatim: account.login).fontWeight(.medium).textSelection(.enabled)
                Spacer()
                if let updated = sections.first?.updated {
                    Text(updated, style: .time).font(.callout).foregroundStyle(.secondary)
                }
                Button { removing = account } label: {
                    Label(loc.t("Отключить", "Disconnect"), systemImage: "minus.circle").labelStyle(.iconOnly)
                }
                .help(loc.t("Отключить аккаунт", "Disconnect account"))
                .buttonStyle(.borderless)
                .disabled(monitor.loading.contains(account.id))
            }
            if sections.isEmpty || sections.allSatisfy({ $0.limits.isEmpty }) {
                Text(verbatim: account.name + " " + account.plan).foregroundStyle(.secondary)
            }
            ForEach(sections.filter { !$0.limits.isEmpty }) { section in
                HStack {
                    Text(verbatim: section.name + " " + section.plan).font(.callout).fontWeight(.medium)
                    if section.stale(at: Date()) {
                        Text(loc.t("Данные устарели", "Outdated")).foregroundStyle(.orange).font(.callout)
                    }
                }
                UsageColumns(ru: ru)
                ForEach(section.limits.indices, id: \.self) { i in
                    let limit = section.limits[i]
                    UsageColumns(ru: ru, limit: limit, periodTitle: section.settingsPeriod(for: limit, ru: ru))
                }
            }
            if let issue = monitor.issues[account.id] {
                Text(account.provider == .claude && issue == .noData ?
                     loc.t("Перезапустите Claude Code. Лимиты появятся после ответа в активной сессии, если тариф их передаёт.",
                           "Restart Claude Code. Limits appear after a response in an active session if your plan provides them.") :
                     issue.message(ru))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var notifications: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { monitor.preferences.notifications }, set: monitor.enableAlerts)) {
                Text(loc.t("Уведомления macOS", "macOS notifications")).fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            if monitor.denied {
                Label(loc.t("Разрешите уведомления для MacOS Utilities в Системных настройках.",
                            "Allow notifications for MacOS Utilities in System Settings."),
                      systemImage: "bell.slash").foregroundStyle(.orange)
            }
            Divider()
            Toggle(loc.t("При смене цвета шкалы, включая сброс", "When the bar changes color, including resets"),
                   isOn: $monitor.preferences.changes)
            Toggle(loc.t("При резком расходе лимита", "When usage spikes"), isOn: $monitor.preferences.spikes)
            HStack(spacing: 18) {
                Stepper(value: $monitor.preferences.threshold, in: 1...100) {
                    HStack {
                        Text(loc.t("Порог", "Threshold"))
                        Spacer()
                        Text(verbatim: "\(monitor.preferences.threshold)%").monospacedDigit().fontWeight(.medium)
                    }
                }
                Divider().frame(height: 20)
                Stepper(value: $monitor.preferences.interval, in: 1...60) {
                    HStack {
                        Text(loc.t("Интервал", "Interval"))
                        Spacer()
                        Text(verbatim: "\(monitor.preferences.interval)" + loc.t(" мин", " min"))
                            .monospacedDigit().fontWeight(.medium)
                    }
                }
            }
            .disabled(!monitor.preferences.spikes)
            Text(loc.t("Первый рост расхода запускает отсчёт. Уведомление придёт, если за выбранный интервал расход вырастет ещё на величину порога. После сброса отсчёт начнётся заново.",
                       "The first increase starts the clock. You’ll get an alert if usage rises by the threshold again within the selected interval. Tracking starts over when the limit resets."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            Text(loc.t("Остаток", "Remaining")).fontWeight(.semibold)
            Spacer()
            ForEach([UsageLevel.green, .orange, .red], id: \.self) { level in
                HStack(spacing: 5) {
                    Circle().fill(level.color).frame(width: 9, height: 9)
                    Text(verbatim: level == .green ? "> 30%" : level == .orange ? "11–30%" : "≤ 10%")
                }
            }
        }
    }
}
