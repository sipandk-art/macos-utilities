import Foundation
import IOKit.pwr_mgt
import ScreenSaverActivity
import SwiftUI

enum AppInfo {
    static let repositoryURL = "https://github.com/sipandk-art/macos-utilities"
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}

/// Держит Mac в рабочем состоянии, пока включён тумблер.
///
/// Для долгих интерактивных задач нужны оба запрета сна — системы и дисплея.
@MainActor
final class KeepAwake: ObservableObject {

    static let shared = KeepAwake()

    @Published private(set) var isOn = false
    @Published private(set) var displaySleepMinutes: Int?

    private var systemAssertion: IOPMAssertionID = 0
    private var displayAssertion: IOPMAssertionID = 0
    private var networkAssertion: IOPMAssertionID = 0
    private var activityTimer: Timer?
    private var backgroundActivity: NSObjectProtocol?
    private let defaultsKey = "keepAwakeEnabled"

    private var didBootstrap = false

    /// Вызывается один раз после первой отрисовки, а не из init: чтение настроек
    /// питания и взятие утверждений меняют @Published, а править состояние
    /// внутри прохода обновления SwiftUI нельзя — это роняет граф отрисовки.
    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        refreshDisplaySleep()
        // Тумблер переживает перезапуск приложения: если его оставили включённым,
        // после запуска утверждения берутся заново.
        if AppDefaults.store.bool(forKey: defaultsKey) { enable() }
    }

    func toggle() { isOn ? disable() : enable() }

    func enable() {
        guard !isOn else { return }
        let name = "MacOS Utilities Keep Awake" as CFString
        let level = IOPMAssertionLevel(kIOPMAssertionLevelOn)
        guard IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleSystemSleep as CFString, level, name, &systemAssertion
        ) == kIOReturnSuccess else { return }
        guard IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleDisplaySleep as CFString, level, name, &displayAssertion
        ) == kIOReturnSuccess else {
            IOPMAssertionRelease(systemAssertion)
            systemAssertion = 0
            return
        }
        var net: IOPMAssertionID = 0
        if IOPMAssertionCreateWithName(
            kIOPMAssertNetworkClientActive as CFString, level, name, &net
        ) == kIOReturnSuccess {
            networkAssertion = net
        }
        startBackgroundActivity()
        isOn = true
        AppDefaults.store.set(true, forKey: defaultsKey)
        refreshDisplaySleep()
    }

    func disable() {
        if systemAssertion != 0 { IOPMAssertionRelease(systemAssertion); systemAssertion = 0 }
        if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }
        if networkAssertion != 0 { IOPMAssertionRelease(networkAssertion); networkAssertion = 0 }
        stopBackgroundActivity()
        isOn = false
        AppDefaults.store.set(false, forKey: defaultsKey)
    }

    private func startBackgroundActivity() {
        // Окно закрыто — и macOS притормаживает фоновое приложение (App Nap):
        // таймер срабатывал бы раз в несколько минут, а не раз в 30 секунд.
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "MacOS Utilities: не давать VPN простаивать")
        Self.refreshIdleTimers()
        let timer = Timer(timeInterval: NetworkPing.interval, repeats: true) { _ in
            Self.refreshIdleTimers()
        }
        timer.fireDate = Date(timeIntervalSinceNow: NetworkPing.interval)
        RunLoop.main.add(timer, forMode: .common)
        activityTimer = timer
    }

    private nonisolated static func refreshIdleTimers() {
        NetworkPing.send()
        // У заставки отдельный таймер. Запрет сна дисплея сам по себе
        // не обновляет время последней активности. CoreServices обновляет его
        // без отправки клавиш и перемещения указателя.
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { return }
        postponeIdleScreenSaver()
    }

    private func stopBackgroundActivity() {
        activityTimer?.invalidate()
        activityTimer = nil
        if let activity = backgroundActivity { ProcessInfo.processInfo.endActivity(activity) }
        backgroundActivity = nil
    }

    /// Через сколько минут бездействия гаснет экран — читаем системную настройку,
    /// чтобы показать её рядом с тумблером, а не заставлять лезть в «Настройки».
    func refreshDisplaySleep() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "live"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n") where line.contains("displaysleep") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 2, let value = Int(parts[1]) {
                displaySleepMinutes = value
                return
            }
        }
    }

    func openDisplaySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")!
        NSWorkspace.shared.open(url)
    }
}

/// Короткий запрос к Google раз в 30 секунд, пока включён режим «не спать».
///
/// При VPN весь трафик идёт через туннель, и запрос не даёт ему простаивать.
/// Обычный ping (ICMP) для этого не годится: VPN-клиенты со своим виртуальным
/// интерфейсом отвечают на него сами — за миллисекунду, туннель не трогая.
enum NetworkPing {
    static let interval: TimeInterval = 30
    /// Google отдаёт здесь пустой ответ 204 — адрес ровно для проверки связи.
    static let url = URL(string: "https://www.gstatic.com/generate_204")!

    /// Ответ не нужен: важен сам трафик через туннель.
    static func send() {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: 10)
        URLSession.shared.dataTask(with: request).resume()
    }
}
