import AppKit
import Carbon

/// Один текущий снимок остаётся доступен при смене раздела и закрытии окна.
@MainActor
final class ScreenshotEditor: ObservableObject {
    static let shared = ScreenshotEditor()

    enum Issue { case permission, capture, save }
    @Published private(set) var document: ScreenshotDocument?
    @Published private(set) var issue: Issue?
    @Published private(set) var busy = false
    @Published var width: CGFloat = 3
    @Published private(set) var hotkeyEnabled = false
    @Published private(set) var hotkeyUnavailable = false
    @Published private(set) var saveFolder: URL
    private var hotkey: GlobalHotKey?
    private let hotkeyKey = "screenshotHotkey"
    private let folderKey = "screenshotSaveFolder"
    private let defaults: UserDefaults

    private let selectArea: () async throws -> CGImage?
    private let authorize: () -> Bool

    func bootstrap() {
        if defaults.bool(forKey: hotkeyKey) { setHotkey(true) }
    }

    func setHotkey(_ enabled: Bool) {
        if enabled && hotkey == nil {
            hotkey = GlobalHotKey(keyCode: UInt32(kVK_ANSI_S),
                                  modifiers: UInt32(cmdKey | controlKey | shiftKey)) { [weak self] in
                DispatchQueue.main.async { self?.capture() }
            }
        } else if !enabled {
            hotkey = nil
        }
        hotkeyEnabled = hotkey != nil
        hotkeyUnavailable = enabled && !hotkeyEnabled
        defaults.set(hotkeyEnabled, forKey: hotkeyKey)
    }

    init(authorize: @escaping () -> Bool = {
        CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    }, selectArea: @escaping () async throws -> CGImage? = ScreenCapture.selectArea,
       defaults: UserDefaults = AppDefaults.store) {
        self.authorize = authorize
        self.selectArea = selectArea
        self.defaults = defaults
        if let path = defaults.string(forKey: folderKey), path.hasPrefix("/") {
            saveFolder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            saveFolder = .desktopDirectory
        }
    }

    func setSaveFolder(_ folder: URL) {
        guard !busy, folder.isFileURL else { return }
        saveFolder = folder
        defaults.set(folder.path, forKey: folderKey)
        if issue == .save { issue = nil }
    }

    var savedInCurrentFolder: URL? {
        guard let url = document?.savedURL, url.deletingLastPathComponent().path == saveFolder.path else {
            return nil
        }
        return url
    }

    // После смены папки можно сохранить ещё одну копию без правок.
    var canSave: Bool { document != nil && !busy && savedInCurrentFolder == nil }

    func capture() {
        guard !busy, WindowPresenter.shared.window?.attachedSheet == nil, allowDiscard() else { return }
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            let presenter = WindowPresenter.shared
            guard authorize() else {
                issue = .permission
                presenter.show(tool: .screenshots)
                return
            }
            let window = presenter.window
            let wasVisible = window?.isVisible == true && window?.isMiniaturized == false && !NSApp.isHidden
            let wasActive = NSApp.isActive
            if wasVisible { window?.orderOut(nil) }
            do {
                // Дать меню и главному окну исчезнуть до показа рамки.
                try await Task.sleep(nanoseconds: 150_000_000)
                guard let image = try await selectArea() else {
                    if wasVisible {
                        if wasActive { presenter.show() } else { window?.orderFront(nil) }
                    }
                    return
                }
                document = ScreenshotDocument(image: image)
            } catch {
                issue = .capture
            }
            presenter.show(tool: .screenshots)
        }
    }

    func append(_ mark: PencilStroke) {
        guard !busy else { return }
        document?.append(mark)
    }

    func undo() { if !busy { document?.undo() } }
    func redo() { if !busy { document?.redo() } }

    func clear() {
        guard !busy, allowDiscard() else { return }
        document = nil
        issue = nil
    }

    func allowDiscard() -> Bool {
        guard let document, document.savedURL == nil, !document.marks.isEmpty else { return true }
        let loc = Localization.shared
        let alert = NSAlert()
        alert.messageText = loc.t("Удалить снимок с пометками?", "Discard the marked-up screenshot?")
        alert.informativeText = loc.t("Пометки ещё не сохранены. Чтобы сохранить их, вернитесь к снимку.",
                                      "Your changes haven't been saved. Return to the screenshot to save them.")
        alert.addButton(withTitle: loc.t("К снимку", "Return to Screenshot"))
        alert.addButton(withTitle: loc.t("Удалить", "Discard")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { return true }
        WindowPresenter.shared.show(tool: .screenshots)
        return false
    }

    func save() {
        guard canSave, let shot = document else { return }
        let folder = saveFolder
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try shot.save(in: folder)
                }.value
                document?.savedURL = url
            } catch {
                issue = .save
            }
        }
    }
}
