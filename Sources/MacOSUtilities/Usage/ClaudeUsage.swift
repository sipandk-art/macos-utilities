import Foundation

enum ClaudeUsage {
    struct Status: Decodable {
        let loggedIn: Bool
        let email: String?
        let subscriptionType: String?
        let orgId: String?
    }

    static func identify(_ profile: UsageAccount) throws -> UsageAccount {
        guard let directory = profile.claudeDirectory else { throw UsageError.settings }
        let env = directory.standardizedFileURL == defaultDirectory.standardizedFileURL
            ? [:] : ["CLAUDE_CONFIG_DIR": directory.path]
        let status: Status = try UsageCLI.run("claude", ["auth", "status", "--json"], environment: env) { _, output in
            try JSONDecoder().decode(Status.self, from: output.readDataToEndOfFile())
        }
        guard status.loggedIn, let email = status.email, !email.isEmpty else { throw UsageError.signIn }
        var account = profile
        account.login = email
        account.plan = status.subscriptionType?.capitalized ?? ""
        account.accountID = status.orgId
        guard profile.login.isEmpty || profile.matches(account) else { throw UsageError.wrongAccount }
        return account
    }

    static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    static func read(_ profile: UsageAccount) throws -> UsageReading {
        let file = profile.folder.appendingPathComponent("claude.json")
        guard let data = try? Data(contentsOf: file) else { throw UsageError.noData }
        let account = try identify(profile)
        return try parse(JSONDecoder().decode(ClaudeSample.self, from: data), account: account)
    }

    static func parse(_ sample: ClaudeSample, account: UsageAccount) throws -> UsageReading {
        let windows = [(sample.limits.five_hour, 300), (sample.limits.seven_day, 10080)]
        let limits = windows.compactMap { window, minutes -> UsageLimit? in
            guard let window, (0...100).contains(window.used_percentage) else { return nil }
            return UsageLimit(minutes: minutes, used: window.used_percentage,
                              reset: window.resets_at.map { Date(timeIntervalSince1970: $0) })
        }
        guard !limits.isEmpty else { throw UsageError.noData }
        let section = UsageSection(id: "\(account.id)/claude", name: "Claude", login: account.login,
                                   plan: account.plan, limits: limits, updated: sample.received)
        return UsageReading(account: account, sections: [section])
    }

    /// Изменение только после явного подключения. Не заменяем чужую команду
    /// и при удалении меняем лишь сохранившуюся часть, которую создали сами.
    static func configure(_ account: UsageAccount, install: Bool, helper: URL) throws {
        guard let directory = account.claudeDirectory else { throw UsageError.settings }
        let file = directory.appendingPathComponent("settings.json")
        let manager = FileManager.default
        if !manager.fileExists(atPath: file.path) && !install { return }
        let original = manager.fileExists(atPath: file.path) ? try Data(contentsOf: file) : Data("{}".utf8)
        guard var settings = try JSONSerialization.jsonObject(with: original) as? [String: Any]
        else { throw UsageError.settings }
        let path = helper.path.replacingOccurrences(of: "'", with: "'\\''")
        let prefix = "'\(path)' \(account.id.uuidString) "
        var status = settings["statusLine"] as? [String: Any] ?? [:]
        let command = status["command"] as? String
        let separator = "pipe | {\n"
        if install {
            if settings["statusLine"] != nil {
                guard status["type"] as? String == "command", let command,
                      !command.isEmpty, !command.contains("/ClaudeBridge'")
                else { throw UsageError.settings }
                status["command"] = prefix + separator + command + "\n}"
            } else {
                status = ["type": "command", "command": prefix + "display"]
            }
            settings["statusLine"] = status
        } else {
            guard let command, let marker = command.range(of: "/ClaudeBridge' \(account.id.uuidString) ") else { return }
            let rest = String(command[marker.upperBound...])
            if rest == "display" {
                settings.removeValue(forKey: "statusLine")
            } else if rest.hasPrefix(separator), rest.hasSuffix("\n}") {
                status["command"] = String(rest.dropFirst(separator.count).dropLast(2))
                settings["statusLine"] = status
            } else { throw UsageError.settings }
        }
        let output = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if manager.fileExists(atPath: file.path) {
            guard (try file.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
                  try Data(contentsOf: file) == original else { throw UsageError.settings }
        }
        try output.write(to: file, options: .atomic)
    }
}
