import AppKit
import Combine
import UserNotifications
import WidgetKit

@MainActor
final class UsageMonitor: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = UsageMonitor()
    private static let profilesKey = "usage.profiles"
    private static let preferencesKey = "usage.preferences"

    @Published private(set) var accounts: [UsageAccount] = []
    @Published private(set) var sections: [UsageSection] = []
    @Published private(set) var issues: [UUID: UsageError] = [:]
    @Published private(set) var loading: Set<UUID> = []
    @Published private(set) var connecting = false
    @Published private(set) var denied = false
    @Published private(set) var nextManualCheck: Date?
    @Published var error: UsageError?
    @Published var preferences = UsagePreferences() {
        didSet {
            guard oldValue != preferences else { return }
            AppDefaults.store.set(try? JSONEncoder().encode(preferences), forKey: Self.preferencesKey)
            trackers.removeAll()
            if preferences.notifications { seedAlerts() }
        }
    }

    private var trackers: [String: UsageTracker] = [:]
    private var nextCheck: [UUID: Date] = [:]
    private var timer: Timer?
    private var language: AnyCancellable?
    private var running = false
    private var ru: Bool { Localization.shared.lang == .ru }
    private var snapshotFile: URL { AppDefaults.supportFolder.appendingPathComponent("Widget/limits.json") }
    private var helper: URL? { Bundle.main.url(forAuxiliaryExecutable: "ClaudeBridge") }

    func bootstrap() {
        guard !running, !AppDefaults.isTestProfile else { return }
        running = true
        let store = AppDefaults.store
        if let data = store.data(forKey: Self.profilesKey) {
            accounts = (try? JSONDecoder().decode([UsageAccount].self, from: data)) ?? []
        }
        if let data = store.data(forKey: Self.preferencesKey),
           let saved = try? JSONDecoder().decode(UsagePreferences.self, from: data) {
            preferences = saved
        }
        if !accounts.isEmpty, let snapshot = UsageSnapshot.read(from: snapshotFile) {
            sections = snapshot.sections.filter { section in accounts.contains { section.id.hasPrefix("\($0.id)/") } }
            for account in accounts {
                if let date = rows(for: account).first?.updated {
                    nextCheck[account.id] = min(Date().addingTimeInterval(60), date.addingTimeInterval(60))
                }
            }
        }
        if Bundle.main.bundleIdentifier == "com.sipandk.macosutilities" {
            UNUserNotificationCenter.current().delegate = self
        }
        language = Localization.shared.$lang.dropFirst().sink { [weak self] value in
            self?.publish(ru: value == .ru)
        }
        if !accounts.isEmpty || FileManager.default.fileExists(atPath: snapshotFile.path) {
            publish(ru: ru)
            seedAlerts()
        }
        refresh()
    }

    func rows(for account: UsageAccount) -> [UsageSection] {
        sections.filter { $0.id.hasPrefix("\(account.id)/") }
    }

    private func persist() {
        AppDefaults.store.set(try? JSONEncoder().encode(accounts), forKey: Self.profilesKey)
        publish(ru: ru)
    }

    private func publish(ru: Bool) {
        guard running else { return }
        let snapshot = UsageSnapshot(ru: ru, sections: accounts.flatMap { account -> [UsageSection] in
            let current = rows(for: account)
            if current.isEmpty {
                return [UsageSection(id: "\(account.id)/pending", name: account.name, login: account.login,
                                     plan: account.plan, limits: [], updated: nil, unavailable: true)]
            }
            return current
        })
        guard snapshot != UsageSnapshot.read(from: snapshotFile) else { return }
        do {
            try snapshot.save(to: snapshotFile)
            WidgetCenter.shared.reloadTimelines(ofKind: UsageSnapshot.kind)
        } catch { self.error = .storage }
    }

    func connect(_ account: UsageAccount) {
        guard running, !connecting else { return }
        error = nil
        if accounts.contains(where: {
            $0.provider == account.provider && !$0.isolated && !account.isolated &&
            $0.claudeDirectory?.standardizedFileURL == account.claudeDirectory?.standardizedFileURL
        }) { error = .duplicate; return }
        connecting = true
        Task {
            defer { connecting = false }
            do {
                let reading = try await Task.detached(priority: .userInitiated) {
                    if account.provider == .openAI {
                        return try CodexUsage.read(account, login: account.isolated)
                    }
                    return UsageReading(account: try ClaudeUsage.identify(account), sections: [])
                }.value
                guard !accounts.contains(where: { $0.matches(reading.account) }) else { throw UsageError.duplicate }
                if account.provider == .claude {
                    guard let helper, FileManager.default.isExecutableFile(atPath: helper.path)
                    else { throw UsageError.cliMissing }
                    try FileManager.default.createDirectory(at: account.folder, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    try ClaudeUsage.configure(account, install: true, helper: helper)
                    issues[account.id] = .noData
                }
                accounts.append(reading.account)
                apply(reading)
                if account.provider == .openAI { nextCheck[account.id] = Date().addingTimeInterval(60) }
                persist()
                schedule()
            } catch {
                if account.isolated || account.provider == .claude {
                    try? FileManager.default.removeItem(at: account.folder)
                }
                self.error = error as? UsageError ?? .unavailable
            }
        }
    }

    func remove(_ account: UsageAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }), !loading.contains(account.id) else { return }
        do {
            if account.provider == .claude {
                guard let helper else { throw UsageError.cliMissing }
                try ClaudeUsage.configure(account, install: false, helper: helper)
            }
            if (account.provider == .claude || account.isolated), FileManager.default.fileExists(atPath: account.folder.path) {
                try FileManager.default.removeItem(at: account.folder)
            }
        } catch { self.error = error as? UsageError ?? .settings; return }
        accounts.remove(at: index)
        sections.removeAll { $0.id.hasPrefix("\(account.id)/") }
        trackers = trackers.filter { !$0.key.hasPrefix("\(account.id)/") }
        issues.removeValue(forKey: account.id)
        nextCheck.removeValue(forKey: account.id)
        self.error = nil
        persist()
        schedule()
    }

    func refreshNow() {
        guard running else { return }
        refresh()
        if loading.isEmpty {
            // Если сетевой запрос был недавно, отдаём виджету уже полученные
            // данные. Время их получения при этом не меняется.
            nextManualCheck = nextCheck.values.min()
            WidgetCenter.shared.reloadTimelines(ofKind: UsageSnapshot.kind)
        }
    }

    /// Разные аккаунты не блокируют друг друга. Ограничение относится и к кнопке ↻.
    private func refresh() {
        guard running else { return }
        let now = Date()
        for account in accounts where !loading.contains(account.id) && (nextCheck[account.id] ?? .distantPast) <= now {
            nextManualCheck = nil
            loading.insert(account.id)
            nextCheck[account.id] = now.addingTimeInterval(60)
            Task {
                do {
                    let reading = try await Task.detached(priority: .utility) {
                        try account.provider == .openAI ? CodexUsage.read(account) : ClaudeUsage.read(account)
                    }.value
                    issues.removeValue(forKey: account.id)
                    if let index = accounts.firstIndex(where: { $0.id == account.id }), accounts[index] != reading.account {
                        accounts[index] = reading.account
                    }
                    apply(reading)
                } catch {
                    issues[account.id] = error as? UsageError ?? .unavailable
                    for i in sections.indices where sections[i].id.hasPrefix("\(account.id)/") {
                        sections[i].unavailable = true
                    }
                }
                loading.remove(account.id)
                persist()
                schedule()
            }
        }
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        guard let next = accounts.filter({ !loading.contains($0.id) })
            .map({ nextCheck[$0.id] ?? .distantPast }).min() else { return }
        let timer = Timer(timeInterval: max(0.1, next.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func apply(_ reading: UsageReading) {
        let account = reading.account
        sections.removeAll { $0.id.hasPrefix("\(account.id)/") }
        sections.append(contentsOf: reading.sections)
        evaluate(reading.sections, for: account)
    }

    private func evaluate(_ values: [UsageSection], for account: UsageAccount) {
        guard preferences.notifications else { return }
        let now = Date()
        for section in values {
            guard !section.unavailable, let date = section.updated,
                  (0...180).contains(now.timeIntervalSince(date)) else { continue }
            for (index, limit) in section.limits.enumerated() {
                guard !limit.isExpired(at: now) else { continue }
                let key = section.id + "/" + (limit.minutes.map(String.init) ?? "slot\(index)")
                if let event = trackers[key, default: UsageTracker()].record(
                    limit, at: date, integerOnly: account.provider == .openAI, preferences: preferences
                ) {
                    notify(section, limit: limit, event: event)
                }
            }
        }
    }

    func enableAlerts(_ enabled: Bool) {
        guard enabled else { preferences.notifications = false; return }
        guard running, Bundle.main.bundleIdentifier == "com.sipandk.macosutilities" else { denied = true; return }
        Task {
            let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            denied = !allowed
            preferences.notifications = allowed
        }
    }

    func checkAuthorization() async {
        guard running, Bundle.main.bundleIdentifier == "com.sipandk.macosutilities" else { return }
        denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    private func seedAlerts() {
        for account in accounts {
            evaluate(rows(for: account), for: account)
        }
    }

    private func notify(_ section: UsageSection, limit: UsageLimit, event: UsageEvent) {
        guard !denied, Bundle.main.bundleIdentifier == "com.sipandk.macosutilities" else { return }
        let loc = Localization.shared
        let content = UNMutableNotificationContent()
        let title: String
        if event.level == .red {
            title = loc.t("Осталось \(limit.displayedRemaining)%", "\(limit.displayedRemaining)% left")
        } else if event.increase != nil {
            title = event.possible ? loc.t("Возможен резкий расход", "Possible usage spike")
                                   : loc.t("Резкий расход", "Usage spike")
        } else {
            title = event.level == .green ? loc.t("Лимит восстановлен", "Limit restored")
                                         : loc.t("Осталось \(limit.displayedRemaining)%", "\(limit.displayedRemaining)% left")
        }
        content.title = "\(section.name) · \(title)"
        content.subtitle = "\(section.login) · \(limit.period(ru))"
        var details: [String] = []
        if let delta = event.increase {
            let amount = Int(delta.rounded())
            let minutes = max(1, Int((event.seconds / 60).rounded()))
            details.append(loc.t("Расход вырос на \(amount)% за \(minutes) мин", "Usage rose by \(amount)% in \(minutes) min"))
        }
        if event.level != .red && (event.increase != nil || event.level == .green) {
            details.append(loc.t("Осталось \(limit.displayedRemaining)%", "\(limit.displayedRemaining)% left"))
        }
        if limit.reset != nil {
            details.append(loc.t("Сброс ", "Resets ") + limit.resetText(ru, now: Date()))
        }
        content.body = details.joined(separator: " · ")
        content.sound = .default
        content.threadIdentifier = section.id
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString,
                                                                      content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completion: @escaping () -> Void) {
        Task { @MainActor in WindowPresenter.shared.show(tool: .widgets) }
        completion()
    }
}
