import AppKit
import Carbon

/// Один текущий снимок остаётся доступен при смене раздела и закрытии окна.
@MainActor
final class ScreenshotEditor: ObservableObject {
    static let shared = ScreenshotEditor()

    enum Issue { case permission, capture, save, copy }
    @Published private(set) var document: ScreenshotDocument?
    @Published private(set) var issue: Issue?
    @Published private(set) var busy = false
    @Published private(set) var copied = false
    private var copyFeedback: Task<Void, Never>?
    private let pasteboard: NSPasteboard
    @Published var cropSelection: CGRect?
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
       defaults: UserDefaults = AppDefaults.store, pasteboard: NSPasteboard = .general) {
        self.authorize = authorize
        self.selectArea = selectArea
        self.defaults = defaults
        self.pasteboard = pasteboard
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
        copied = false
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
                cropSelection = nil
                document = ScreenshotDocument(image: image)
            } catch {
                issue = .capture
            }
            presenter.show(tool: .screenshots)
        }
    }

    func append(_ mark: PencilStroke) {
        guard !busy else { return }
        copied = false
        document?.append(mark)
    }

    func beginCrop() {
        guard !busy, let document else { return }
        copied = false
        cropSelection = CGRect(origin: .zero, size: document.size)
    }

    func applyCrop() {
        guard !busy, let rect = cropSelection else { return }
        document?.crop(to: rect)
        cropSelection = nil
    }

    func undo() { if !busy { copied = false; document?.undo() } }
    func redo() { if !busy { copied = false; document?.redo() } }

    func copy() {
        guard let shot = document, !busy else { return }
        busy = true
        issue = nil
        copyFeedback?.cancel()
        copied = false
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try shot.pngData()
                }.value
                let item = NSPasteboardItem()
                guard item.setData(data, forType: .png) else { issue = .copy; return }
                pasteboard.clearContents()
                guard pasteboard.writeObjects([item]) else { issue = .copy; return }
                copied = true
                copyFeedback = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    if !Task.isCancelled { self?.copied = false }
                }
            } catch {
                issue = .copy
            }
        }
    }

    func clear() {
        guard !busy, allowDiscard() else { return }
        cropSelection = nil
        document = nil
        issue = nil
    }

    func allowDiscard() -> Bool {
        guard let document, document.savedURL == nil, document.canUndo else { return true }
        let loc = Localization.shared
        let alert = NSAlert()
        alert.messageText = loc.t("Закрыть снимок без сохранения?", "Discard the edited screenshot?")
        alert.informativeText = loc.t("Изменения ещё не сохранены в файл. Чтобы сохранить их, вернитесь к снимку.",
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
