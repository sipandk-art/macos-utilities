import SwiftUI

/// Меню доступно даже при запуске без единого окна. Главное окно создаём
/// по запросу и держим в одном экземпляре независимо от жизненного цикла View.
@MainActor
final class WindowPresenter: NSObject, NSWindowDelegate {
    static let shared = WindowPresenter()
    private(set) var window: NSWindow?
    let navigation = ToolNavigation()

    private let key = "showWindowAtLaunch"

    var showsWindowAtLaunch: Bool {
        AppDefaults.store.object(forKey: key) as? Bool ?? true
    }

    func rememberWindowState() {
        AppDefaults.store.set(window != nil, forKey: key)
    }

    func show(tool: Tool? = nil) {
        if let tool { navigation.selection = tool }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        let main = window ?? makeWindow()
        if NSApp.isHidden { NSApp.unhide(nil) }
        if main.isMiniaturized { main.deminiaturize(nil) }
        main.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        trace("показано главное окно")
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: RootView(navigation: navigation))
        if #available(macOS 14, *) { host.sceneBridgingOptions = [] }
        let main = NSWindow(contentViewController: host)
        main.title = "MacOS Utilities"
        main.identifier = NSUserInterfaceItemIdentifier("main")
        main.isReleasedWhenClosed = false
        main.isRestorable = false
        main.delegate = self
        main.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        main.toolbar = toolbar
        main.collectionBehavior.insert(.moveToActiveSpace)
        // 244 pt под боковую панель и 656 под содержимое. Высота — по
        // самому высокому разделу с запасом на баннер (см. --measure).
        main.setContentSize(NSSize(width: 900, height: 780))
        main.center()
        main.setFrameAutosaveName(AppDefaults.isTestProfile ? "MainWindowTest" : "MainWindow")
        window = main
        return main
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        // Выход из режима обычного приложения — после завершения закрытия.
        // Если пользователь тут же открыл окно снова, оставляем его в Dock.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window == nil else { return }
            NSApp.setActivationPolicy(.accessory)
            self.trace("главное окно закрыто, осталась строка меню")
        }
    }

    private func trace(_ text: String) {
        guard AutoSwitcher.tracing else { return }
        FileHandle.standardError.write(Data(("[окно] " + text + "\n").utf8))
    }
}

extension WindowPresenter: NSToolbarDelegate {
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        nil // Стандартную кнопку создаёт AppKit.
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar]
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let menuBar = MenuBarController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let presenter = WindowPresenter.shared
        let rendering = Snapshot.isRequested || Snapshot.isMeasureRequested
        let selftest = CommandLine.arguments.contains("--selftest")
        let showsWindow = !selftest && !rendering && presenter.showsWindowAtLaunch
        NSApp.setActivationPolicy(showsWindow ? .regular : .accessory)

        // Без окон приложение выглядит для системы бездельником, и она вправе
        // снять процесс, чтобы освободить память. Для значка в строке меню это
        // недопустимо: вместе с процессом молча умерло бы автопереключение.
        ProcessInfo.processInfo.disableSuddenTermination()
        ProcessInfo.processInfo.disableAutomaticTermination("значок в строке меню")
        if !rendering && !selftest {
            menuBar.install()
            // Фоновые режимы поднимаются сами: если автопереключение было
            // включено, оно должно работать сразу после входа в систему,
            // а не после того, как человек откроет окно.
            AutoSwitcher.shared.bootstrap()
            KeepAwake.shared.bootstrap()
            ClipboardHistory.shared.bootstrap()
            ScreenshotEditor.shared.bootstrap()
            UsageMonitor.shared.bootstrap()

            if showsWindow { presenter.show() }
        }
        if Snapshot.isRequested { Snapshot.run() }
        if Snapshot.isMeasureRequested { Snapshot.measure() }
        if selftest {
            exit(AutoSwitcher.selftest() ? 0 : 1)
        }
    }
    /// Закрытие окна никогда не завершает приложение: оно остаётся значком
    /// в строке меню, и выйти можно пунктом «Выйти» в его меню. Иначе
    /// закрытие окна молча выключало бы фоновые режимы.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let editor = ScreenshotEditor.shared
        return !editor.busy && editor.allowDiscard() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !Snapshot.isRequested && !Snapshot.isMeasureRequested else { return }
        WindowPresenter.shared.rememberWindowState()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !AppDefaults.isTestProfile else { return }
        if urls.contains(UsageSnapshot.settings) {
            WindowPresenter.shared.show(tool: .widgets)
        } else if urls.contains(UsageSnapshot.refresh) {
            UsageMonitor.shared.refreshNow()
        }
    }

    /// Finder и Dock используют то же окно, что и меню. Повторную
    /// обработку системой отключаем, чтобы не открывать второе окно.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowPresenter.shared.show()
        return false
    }
}

@main
struct MacOSUtilitiesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // У приложения в строке меню нет автоматически создаваемого окна.
        // Команды приложения остаются за SwiftUI.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) { }
            CommandGroup(replacing: .newItem) { }
            CommandGroup(after: .appInfo) {
                Button("Репозиторий на GitHub") {
                    if let url = URL(string: AppInfo.repositoryURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}
