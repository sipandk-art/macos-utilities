import XCTest
@testable import MacOSUtilities

final class UsageTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var prefs = UsagePreferences(notifications: true)
    var tracker = UsageTracker()

    func record(_ used: Double, _ seconds: Double, reset: Double = 20000) -> UsageEvent? {
        let limit = UsageLimit(minutes: 10080, used: used, reset: now.addingTimeInterval(reset))
        return tracker.record(limit, at: now.addingTimeInterval(seconds), preferences: prefs)
    }

    func testDefaultSpikeAndPrecision() {
        XCTAssertEqual(prefs.threshold, 1)
        XCTAssertEqual(prefs.interval, 5)
        XCTAssertNil(record(22, -60))
        XCTAssertNil(record(22.49, 0))
        XCTAssertNil(record(22.51, 60)) // округление изменилось, разница 0,02
        XCTAssertNil(record(23.48, 180))
        let event = record(23.49, 300)
        XCTAssertEqual(event?.increase, 1)
        XCTAssertEqual(event?.seconds, 300)
        XCTAssertNil(record(24.6, 360))
    }

    func testAlertForEachBandOnlyOnce() {
        prefs.spikes = false
        XCTAssertNil(record(65, 0))
        XCTAssertEqual(record(70, 60)?.level, .orange)
        XCTAssertNil(record(70, 120))
        XCTAssertNil(record(89, 180))
        XCTAssertEqual(record(90, 240)?.level, .red)
        XCTAssertNil(record(94, 300))
        XCTAssertEqual(record(0, 360, reset: 30000)?.level, .green)
    }

    func testSlowSingleStepsDoNotTriggerEvenWithMinutePolling() {
        XCTAssertNil(record(39, 0))
        XCTAssertNil(record(40, 60))
        for minute in 2...60 {
            XCTAssertNil(record(40, Double(minute * 60)))
        }
        XCTAssertNil(record(41, 3660))
        XCTAssertNil(record(41, 3720))
        let event = record(42, 3780)
        XCTAssertEqual(event?.increase, 1)
        XCTAssertEqual(event?.seconds, 120)
    }

    func testFirstIncreaseJustStartsTimingAndCooldownDoesNotHideColorChanges() {
        XCTAssertNil(record(87, 0))
        XCTAssertNil(record(88, 60))
        XCTAssertEqual(record(89, 120)?.increase, 1)
        let event = record(91, 180)
        XCTAssertEqual(event?.level, .red)
        XCTAssertNil(event?.increase)
        XCTAssertNil(record(91, 220))
        XCTAssertNil(record(92, 360))
        let next = record(93, 420)
        XCTAssertEqual(next?.increase, 1)
        XCTAssertEqual(next?.seconds, 60)
    }

    func testCustomThresholdMissingSamplesAndResets() {
        prefs.threshold = 3
        prefs.interval = 2
        XCTAssertNil(record(3, 0))
        XCTAssertNil(record(5, 65))
        XCTAssertNil(record(6, 130))
        XCTAssertEqual(record(8, 185)?.increase, 3)
        XCTAssertNil(record(16, 600))
        XCTAssertNil(record(20, 660, reset: 21000))
        XCTAssertNil(record(25, 660, reset: 21000))
        XCTAssertNil(record(25, 720, reset: 21000))
        XCTAssertEqual(record(28, 780, reset: 21000)?.increase, 3)
        XCTAssertNil(record(30, 670, reset: 666))
    }

    func testSingleEventWhenBothTriggersFire() {
        XCTAssertNil(record(87, -60))
        XCTAssertNil(record(88, 0))
        let alert = record(92, 60)
        XCTAssertEqual(alert?.level, .red)
        XCTAssertEqual(alert?.increase, 4)
    }

    func testSparseUpdatesWithinFiveMinutes() {
        XCTAssertNil(record(46, -60))
        XCTAssertNil(record(47, 0))
        let alert = record(48, 240)
        XCTAssertEqual(alert?.increase, 1)
        XCTAssertEqual(alert?.seconds, 240)
        XCTAssertNil(record(51, 541))
    }

    func testFlatPollsCannotShortenTimeBetweenChanges() {
        XCTAssertNil(record(10, 0))
        XCTAssertNil(record(11, 60))
        XCTAssertNil(record(11, 180))
        XCTAssertNil(record(11, 360))
        XCTAssertNil(record(12, 361))
        XCTAssertNil(record(12, 481))
        XCTAssertEqual(record(13, 661)?.seconds, 300)
    }

    func testDecreaseStartsNewObservationAndIgnoresOldSamples() {
        XCTAssertNil(record(30, 0))
        XCTAssertNil(record(31, 60))
        XCTAssertNil(record(29, 120))
        XCTAssertNil(record(30, 180))
        XCTAssertNil(record(31, 180))
        XCTAssertNil(record(35, 150))
        XCTAssertEqual(record(31, 240)?.seconds, 60)
    }

    func testFirstTransitionStillNotifiesAboutColor() {
        XCTAssertNil(record(69, 0))
        let alert = record(70, 60)
        XCTAssertEqual(alert?.level, .orange)
        XCTAssertNil(alert?.increase)
        XCTAssertEqual(record(72, 120)?.increase, 2)
    }

    func testDisabledAndChangesOnly() {
        prefs.notifications = false
        XCTAssertNil(record(10, 0))
        XCTAssertNil(record(99, 60))
        prefs.notifications = true
        prefs.changes = false
        prefs.spikes = false
        XCTAssertNil(record(20, 120))
        XCTAssertNil(record(95, 180))
    }

    func testWholeNumberLabelsAreComplementary() {
        for value in [0, 12.4, 12.5, 23.88, 69.5, 89.8, 99.1, 100] {
            let item = UsageLimit(minutes: 300, used: value, reset: nil)
            XCTAssertEqual(item.displayedRemaining + item.displayedUsed, 100)
            XCTAssertEqual(item.displayedUsed, Int(value.rounded()))
            XCTAssertEqual(item.period(true), "5 ч")
            XCTAssertEqual(item.period(false), "5 hr")
        }
    }

    func testOpenAIIdentityAndIndependentBuckets() throws {
        let data = Data(#"{"rateLimits":{"limitId":"codex","primary":{"windowDurationMins":300,"usedPercent":1}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":22,"windowDurationMins":10080,"resetsAt":1900000000}},"chatgpt":{"primary":{"usedPercent":22,"windowDurationMins":10080,"resetsAt":1900000000}}}}"#.utf8)
        let response = try JSONDecoder().decode(CodexUsage.Response.self, from: data)
        let user = CodexUsage.IdentityResponse(account: .init(type: "chatgpt", email: "u@example.com", planType: "prolite"))
        let reading = try CodexUsage.parse(user, response, profile: UsageAccount(.openAI), at: now)
        XCTAssertEqual(reading.sections.map(\.name), ["ChatGPT", "Codex"])
        XCTAssertEqual(reading.account.plan, "Pro 100")
        XCTAssertEqual(reading.sections.flatMap(\.limits).map(\.used), [22, 22])
        var other = reading.account
        other.login = "other@example.com"
        XCTAssertThrowsError(try CodexUsage.parse(user, response, profile: other, at: now)) {
            XCTAssertEqual($0 as? UsageError, .wrongAccount)
        }
        let shared = Data(#"{"rateLimits":{"limitName":"ChatGPT + Codex","primary":{"usedPercent":12}}}"#.utf8)
        let parsed = try CodexUsage.parse(user, JSONDecoder().decode(CodexUsage.Response.self, from: shared),
                                          profile: UsageAccount(.openAI), at: now)
        XCTAssertEqual(parsed.sections.map(\.name), ["ChatGPT + Codex"])
        XCTAssertNil(parsed.sections[0].limits[0].reset)
    }

    func testSettingsOnlyShowsActualQuotaRows() throws {
        let account = CodexUsage.IdentityResponse(account: .init(type: "chatgpt", email: "u@example.com", planType: "pro"))
        let data = Data(#"{"rateLimits":{"limitId":"codex","primary":{"windowDurationMins":10080,"usedPercent":29}},"rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"windowDurationMins":10080,"usedPercent":29}}}}"#.utf8)
        let response = try JSONDecoder().decode(CodexUsage.Response.self, from: data)
        let reading = try CodexUsage.parse(account, response, profile: UsageAccount(.openAI), at: now)
        XCTAssertEqual(reading.sections.count, 1)
        let section = try XCTUnwrap(reading.sections.first)
        XCTAssertEqual(section.limits.map { section.settingsPeriod(for: $0, ru: true) }, ["Неделя"])
        XCTAssertEqual(section.limits.map { section.settingsPeriod(for: $0, ru: false) }, ["Week"])
    }

    func testMonthlyQuotaLabelIsExplicitAndOnlyInSettings() throws {
        let data = Data(#"{"rateLimitsByLimitId":{"codex":{"limitName":"Monthly quota","primary":{"windowDurationMins":10080,"usedPercent":45},"secondary":{"windowDurationMins":43200,"usedPercent":17,"resetsAt":1900000000}}}}"#.utf8)
        let response = try JSONDecoder().decode(CodexUsage.Response.self, from: data)
        let account = CodexUsage.IdentityResponse(account: .init(type: "chatgpt", email: "u@example.com", planType: "team"))
        let reading = try CodexUsage.parse(account, response, profile: UsageAccount(.openAI), at: now)
        let section = try XCTUnwrap(reading.sections.first)
        XCTAssertEqual(section.limits.map { section.settingsPeriod(for: $0, ru: true) }, ["Неделя", "Месяц"])
        XCTAssertEqual(section.limits.map { section.settingsPeriod(for: $0, ru: false) }, ["Week", "Month"])
        let monthly = try XCTUnwrap(section.limits.last)
        XCTAssertEqual(monthly.displayedRemaining, 83)
        XCTAssertEqual(monthly.period(true), "30 д")
        let rolling = UsageSection(id: "account/codex", name: "Codex", login: "", plan: "",
                                   limits: [monthly], updated: now)
        XCTAssertEqual(rolling.settingsPeriod(for: monthly, ru: true), "30 д")
    }

    func testExplicitMonthlyIdentifierWithNoReportedDuration() {
        let limit = UsageLimit(minutes: nil, used: 61, reset: nil)
        let section = UsageSection(id: "account/codex_monthly", name: "Codex", login: "", plan: "",
                                   limits: [limit], updated: now)
        XCTAssertEqual(section.settingsPeriod(for: limit, ru: true), "Месяц")
        XCTAssertEqual(section.settingsPeriod(for: limit, ru: false), "Month")
        let localized = UsageSection(id: "account/codex", name: "Месячная квота", login: "", plan: "",
                                     limits: [limit], updated: now)
        XCTAssertEqual(localized.settingsPeriod(for: limit, ru: false), "Month")
    }

    func testClaudeWhitelistsFieldsAndPreservesPrecision() throws {
        let doc = Data(#"{"transcript_path":"private","rate_limits":{"five_hour":{"used_percentage":61.51,"resets_at":1900000000},"seven_day":{"used_percentage":1.1}}}"#.utf8)
        let sample = try XCTUnwrap(ClaudeSample.parse(doc, at: now))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(sample), as: UTF8.self).contains("private"))
        XCTAssertEqual(sample.summary, "5h 62% · 7d 1%")
        let reading = try ClaudeUsage.parse(sample, account: UsageAccount(.claude))
        XCTAssertEqual(reading.sections[0].limits.map(\.used), [61.51, 1.1])
        XCTAssertNil(try ClaudeSample.parse(Data("{}".utf8), at: now))
    }

    func testClaudeRestoresExistingCommandAndOtherSettings() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        let settings = #"{"statusLine":{"command":"cat | jq .model","type":"command","padding":2},"theme":"dark"}"#
        try Data(settings.utf8).write(to: file)
        let account = UsageAccount(.claude, directory: folder)
        let helper = folder.appendingPathComponent("a'b/ClaudeBridge")
        try ClaudeUsage.configure(account, install: true, helper: helper)
        let modified = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(modified.contains("cat | jq .model"))
        XCTAssertThrowsError(try ClaudeUsage.configure(account, install: true, helper: helper))
        try ClaudeUsage.configure(account, install: false, helper: helper)
        let original = try JSONSerialization.jsonObject(with: Data(settings.utf8)) as? NSDictionary
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary, original)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testWidgetPrivacyAndOverflow() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sections = [10.0, 20, 50, 80, 90, 99].map { used in
            UsageSection(id: "\(used)", name: "Claude", login: "u@example.com", plan: "Pro",
                limits: [UsageLimit(minutes: 10080, used: used, reset: nil)], updated: now)
        }
        let snapshot = UsageSnapshot(ru: true, sections: sections)
        let file = folder.appendingPathComponent("Widget/limits.json")
        try snapshot.save(to: file)
        XCTAssertEqual(snapshot, UsageSnapshot.read(from: file))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        let layout = UsageWidgetLayout(snapshot: snapshot, medium: true, height: 110, now: now)
        XCTAssertEqual(layout.hidden, 4)
        XCTAssertEqual(layout.sections.first?.limits[0].used, 99)
        XCTAssertTrue(sections[0].stale(at: now.addingTimeInterval(181)))
    }

    func testWidgetLowestRemainingChangesAtReset() {
        let short = UsageLimit(minutes: 300, used: 93.2, reset: now.addingTimeInterval(1))
        let week = UsageLimit(minutes: 10080, used: 93.1, reset: now.addingTimeInterval(3600))
        let section = UsageSection(id: "one", name: "Codex", login: "a@example.com", plan: "Plus",
                                   limits: [week, short], updated: now)
        XCTAssertEqual(section.lowestRemaining(at: now), short)
        XCTAssertEqual(section.lowestRemaining(at: now.addingTimeInterval(1)), week)
        XCTAssertNil(section.lowestRemaining(at: now.addingTimeInterval(3600)))
        XCTAssertEqual(section.limits.count, 2)
    }

    func testWidgetLayoutBothSizesAndOverflow() {
        let sections = [10.0, 98, 50].map { used in
            UsageSection(id: "\(used)", name: "Codex", login: "u@example.com", plan: "Plus",
                         limits: [UsageLimit(minutes: 300, used: used, reset: nil),
                                  UsageLimit(minutes: 10080, used: 7, reset: nil)], updated: now)
        }
        for (medium, height) in [(true, 98.0), (true, 110.0), (false, 262.0), (false, 286.0)] {
            let pair = UsageSnapshot(ru: true, sections: Array(sections.prefix(2)))
            let layout = UsageWidgetLayout(snapshot: pair, medium: medium, height: height, now: now)
            XCTAssertEqual(layout.sections, pair.sections)
            XCTAssertEqual(layout.hidden, 0)
            XCTAssertEqual(layout.compact, medium)
            let cost = medium ? UsageWidgetLayout.summary :
                UsageWidgetLayout.identity + 2 * (UsageWidgetLayout.detail + layout.rowGap)
            XCTAssertEqual((cost + layout.sectionGap) * 2, height, accuracy: 0.01)
            let all = UsageSnapshot(ru: false, sections: sections)
            let overflow = UsageWidgetLayout(snapshot: all, medium: medium, height: height, now: now)
            XCTAssertEqual(overflow.sections, Array(sections.dropFirst()))
            XCTAssertEqual(overflow.hidden, 1)
        }
    }

    func testWidgetPrioritizesCurrentLimitsAndHandlesEmptySections() {
        let expired = UsageLimit(minutes: 300, used: 100, reset: now)
        let week = UsageLimit(minutes: 10080, used: 41, reset: nil)
        let sections = [[expired], [], [week]].enumerated().map { index, limits in
            UsageSection(id: "\(index)", name: "Claude", login: "u@example.com", plan: "Pro",
                         limits: limits, updated: now)
        }
        let snapshot = UsageSnapshot(ru: true, sections: sections)
        let medium = UsageWidgetLayout(snapshot: snapshot, medium: true, height: 110, now: now)
        XCTAssertEqual(medium.sections.first, sections[2])
        XCTAssertEqual(medium.hidden, 1)
        let large = UsageWidgetLayout(snapshot: snapshot, medium: false, height: 286, now: now)
        XCTAssertEqual(large.sections, sections)
        XCTAssertEqual(large.hidden, 0)
        XCTAssertEqual(week.resetText(true, now: now, numeric: true), "—")
    }

    func testConnectedCodexReadOnly() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACOS_UTILITIES_CODEX_TEST"] == "1")
        let reading = try CodexUsage.read(UsageAccount(.openAI))
        XCTAssertFalse(reading.account.login.isEmpty)
        XCTAssertFalse(reading.sections.flatMap(\.limits).isEmpty)
    }

    func testConnectedClaudeReadOnly() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACOS_UTILITIES_CLAUDE_TEST"] == "1")
        let account = try ClaudeUsage.identify(UsageAccount(.claude, directory: ClaudeUsage.defaultDirectory))
        XCTAssertFalse(account.login.isEmpty)
    }

    func testClaudeDoesNotClobberUserEdits() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let account = UsageAccount(.claude, directory: folder)
        let helper = folder.appendingPathComponent("ClaudeBridge")
        let file = folder.appendingPathComponent("settings.json")
        try ClaudeUsage.configure(account, install: true, helper: helper)
        let manual = Data(#"{"statusLine":{"type":"command","command":"example"}}"#.utf8)
        try manual.write(to: file)
        try ClaudeUsage.configure(account, install: false, helper: helper)
        XCTAssertEqual(try Data(contentsOf: file), manual)
    }
}
