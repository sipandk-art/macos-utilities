import Foundation

struct UsageAccount: Codable, Equatable, Identifiable {
    enum Provider: String, Codable { case openAI, claude }
    let id: UUID
    let provider: Provider
    /// Для Claude это каталог настроек. У отдельного входа Codex каталог
    /// вычисляется по UUID, чтобы при отключении не удалить чужие файлы.
    let claudeDirectory: URL?
    let isolated: Bool
    var login: String
    var plan: String
    var accountID: String?

    init(_ provider: Provider, isolated: Bool = false, directory: URL? = nil) {
        id = UUID()
        self.provider = provider
        self.isolated = isolated
        claudeDirectory = directory
        login = ""
        plan = ""
    }

    var name: String { provider == .openAI ? "OpenAI" : "Claude" }
    var folder: URL { AppDefaults.supportFolder.appendingPathComponent("Profiles/\(id.uuidString)") }

    func matches(_ other: UsageAccount) -> Bool {
        guard provider == other.provider, login.caseInsensitiveCompare(other.login) == .orderedSame else { return false }
        if let a = accountID, let b = other.accountID { return a == b }
        return true
    }
}

enum UsageError: Error, Equatable {
    case cliMissing, signIn, wrongAccount, noData, unavailable, duplicate, settings, timedOut, storage

    func message(_ ru: Bool) -> String {
        switch self {
        case .cliMissing: return ru ? "Не найдена программа командной строки." : "CLI not found."
        case .signIn: return ru ? "Сначала войдите в аккаунт в приложении провайдера." : "Sign in to the provider’s app first."
        case .wrongAccount: return ru ? "Профиль сменился. Войдите в прежний аккаунт." : "Profile changed. Sign in to the original account."
        case .noData: return ru ? "Нет данных о лимитах." : "No usage data available."
        case .unavailable: return ru ? "Не удалось обновить данные." : "Could not refresh usage."
        case .duplicate: return ru ? "Этот аккаунт уже подключён." : "This account is already connected."
        case .settings: return ru ? "Проверьте statusLine в settings.json Claude Code." : "Check statusLine in Claude Code’s settings.json."
        case .timedOut: return ru ? "Время ожидания истекло." : "The request timed out."
        case .storage: return ru ? "Не удалось записать данные виджета." : "Could not save widget data."
        }
    }
}

struct UsageReading {
    let account: UsageAccount
    let sections: [UsageSection]
}

/// Ответ account/read и ответ account/rateLimits/read. Секреты CLI не читаем.
enum CodexUsage {
    struct Identity: Decodable {
        let type: String
        let email: String?
        let planType: String?
    }
    struct IdentityResponse: Decodable { let account: Identity? }
    struct Window: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?
    }
    struct Bucket: Decodable {
        let limitId: String?
        let limitName: String?
        let planType: String?
        let primary: Window?
        let secondary: Window?
    }
    struct Response: Decodable {
        let accountId: String?
        let rateLimits: Bucket?
        let rateLimitsByLimitId: [String: Bucket]?
    }

    static func plan(_ type: String?) -> String {
        switch type?.lowercased() {
        case "prolite": return "Pro 100"
        case "promax": return "Pro 200"
        default: return type?.capitalized ?? ""
        }
    }

    static func parse(_ identity: IdentityResponse, _ response: Response,
                      profile: UsageAccount, at date: Date) throws -> UsageReading {
        guard let user = identity.account, user.type == "chatgpt",
              let login = user.email, !login.isEmpty else { throw UsageError.signIn }
        var account = profile
        account.login = login
        account.accountID = response.accountId ?? profile.accountID
        account.plan = plan(user.planType)
        guard profile.login.isEmpty || profile.matches(account) else { throw UsageError.wrongAccount }
        var buckets = response.rateLimitsByLimitId ?? [:]
        // rateLimits дублирует основную запись полной карты в новых версиях CLI.
        if buckets.isEmpty, let main = response.rateLimits { buckets[main.limitId ?? "codex"] = main }
        var sections: [UsageSection] = []
        for key in buckets.keys.sorted() {
            guard let bucket = buckets[key] else { continue }
            let identifier = bucket.limitId ?? key
            let name: String
            if let label = bucket.limitName, !label.isEmpty {
                name = label
            } else {
                switch identifier.lowercased() {
                case "codex": name = "Codex"
                case "chatgpt": name = "ChatGPT"
                default: name = identifier
                }
            }
            let limits = [bucket.primary, bucket.secondary].compactMap { window -> UsageLimit? in
                guard let window, (0...100).contains(window.usedPercent) else { return nil }
                return UsageLimit(minutes: window.windowDurationMins, used: window.usedPercent,
                                  reset: window.resetsAt.map { Date(timeIntervalSince1970: $0) })
            }
            guard !limits.isEmpty else { continue }
            let id = "\(account.id)/\(identifier)"
            guard !sections.contains(where: { $0.id == id }) else { continue }
            sections.append(UsageSection(id: id, name: name, login: login,
                                         plan: plan(bucket.planType ?? user.planType), limits: limits, updated: date))
        }
        guard !sections.isEmpty else { throw UsageError.noData }
        return UsageReading(account: account, sections: sections)
    }

    static func read(_ account: UsageAccount, login: Bool = false) throws -> UsageReading {
        var env: [String: String] = [:]
        var args: [String] = []
        if account.isolated {
            try FileManager.default.createDirectory(at: account.folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            env["CODEX_HOME"] = account.folder.path
            args = ["-c", "cli_auth_credentials_store=\"file\""]
            if login {
                try UsageCLI.run("codex", args + ["login"], environment: env, timeout: 180) { _, output in
                    _ = output.readDataToEndOfFile()
                }
            }
        }
        return try UsageCLI.run("codex", args + ["app-server"], environment: env) { input, output in
            var buffer = Data()
            func rpc<T: Decodable>(_ method: String, _ id: Int, _ params: [String: Any]) throws -> T {
                let request: [String: Any] = ["id": id, "method": method, "params": params]
                try input.write(contentsOf: JSONSerialization.data(withJSONObject: request) + Data([10]))
                while true {
                    if let newline = buffer.firstIndex(of: 10) {
                        let data = buffer[..<newline]
                        buffer.removeSubrange(...newline)
                        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              message["id"] as? Int == id, message["method"] == nil else { continue }
                        guard let result = message["result"] as? [String: Any] else { throw UsageError.unavailable }
                        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: result))
                    }
                    // Двусторонний протокол: сервер ждёт следующий запрос, не закрывая stdout.
                    let block = output.availableData
                    guard !block.isEmpty, buffer.count < 4_194_304
                    else { throw UsageError.unavailable }
                    buffer.append(block)
                }
            }
            struct Hello: Decodable {}
            let _: Hello = try rpc("initialize", 1, ["clientInfo": ["name": "macos_utilities", "version": AppInfo.version]])
            try input.write(contentsOf: Data("{\"method\":\"initialized\"}\n".utf8))
            let user: IdentityResponse = try rpc("account/read", 2, ["refreshToken": false])
            guard user.account?.type == "chatgpt" else { throw UsageError.signIn }
            let result: Response = try rpc("account/rateLimits/read", 3, [:])
            return try parse(user, result, profile: account, at: Date())
        }
    }
}

enum UsageCLI {
    static func executable(_ name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.npm-global/bin"]
        if name == "codex" {
            paths = ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS",
                     "/Applications/Codex.app/Contents/Resources"] + paths
        }
        return paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Запускается только вне главного потока. Никаких запросов к моделям.
    static func run<T>(_ name: String, _ arguments: [String], environment: [String: String],
                       timeout: TimeInterval = 20, body: (FileHandle, FileHandle) throws -> T) throws -> T {
        guard let executable = executable(name) else { throw UsageError.cliMissing }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = URL(fileURLWithPath: "/private/tmp")
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        for key in ["OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN", "ANTHROPIC_API_KEY",
                    "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"] { env.removeValue(forKey: key) }
        process.environment = env.merging(environment) { _, new in new }
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Если CLI закрыл канал до ответа, ошибка записи не должна завершить приложение.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1
        else { throw UsageError.unavailable }
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        let watchdog = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer {
            watchdog.cancel()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        do {
            let result = try body(input.fileHandleForWriting, output.fileHandleForReading)
            guard Date() < deadline else { throw UsageError.timedOut }
            return result
        } catch {
            if Date() >= deadline { throw UsageError.timedOut }
            throw error
        }
    }
}
