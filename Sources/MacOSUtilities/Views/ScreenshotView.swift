import SwiftUI

struct ScreenshotView: View {
    @ObservedObject var editor: ScreenshotEditor
    @EnvironmentObject private var loc: Localization

    var body: some View {
        VStack(spacing: Metrics.stack) {
            PageHeader(symbol: Tool.screenshots.symbol, tint: Tool.screenshots.tint,
                       title: Tool.screenshots.title(loc),
                       subtitle: loc.t("Выделите область, добавьте пометки и сохраните снимок в PNG.",
                                       "Select an area, draw on it and save the screenshot as a PNG."))
            if let issue = editor.issue { warning(issue) }
            VStack(spacing: 0) {
                if let doc = editor.document {
                    Group {
                        if editor.cropSelection != nil {
                            HStack {
                                Label(loc.t("Обрезка", "Crop"), systemImage: "crop")
                                Spacer()
                                Button(loc.t("Отмена", "Cancel")) { editor.cropSelection = nil }
                                    .keyboardShortcut(.cancelAction)
                                Button(loc.t("Применить", "Apply"), action: editor.applyCrop)
                                    .buttonStyle(.borderedProminent)
                                    .keyboardShortcut(.defaultAction)
                            }
                        } else {
                            toolbar(doc)
                        }
                    }
                    .padding(12)
                    Divider()
                    MarkupCanvas(document: doc, width: editor.width, append: editor.append, crop: $editor.cropSelection)
                        .id(ObjectIdentifier(doc.image))
                        .padding(12)
                        .background(Color.primary.opacity(0.045))
                    Divider()
                    status(doc).padding(12)
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "rectangle.dashed.badge.record")
                            .font(.system(size: 42, weight: .light))
                            .foregroundStyle(.secondary)
                        Button(loc.t("Выбрать область", "Select Area"), action: editor.capture)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        Text(loc.t("Растяните рамку мышью. Esc отменяет выбор.",
                                   "Drag to select an area. Press Esc to cancel."))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .disabled(editor.busy)
            .frame(minHeight: 240)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(.primary.opacity(0.1)))
            Card { settings }
        }
        .padding(Metrics.gutter)
        .frame(minWidth: 450, minHeight: 540)
    }

    private var folderName: String {
        editor.saveFolder.path == URL.desktopDirectory.path
            ? loc.t("Рабочий стол", "Desktop")
            : (editor.saveFolder.path as NSString).abbreviatingWithTildeInPath
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { editor.hotkeyEnabled }, set: editor.setHotkey)) {
                HStack {
                    Text(loc.t("Снимок из любого приложения", "Capture from any app"))
                    Spacer()
                    Text("⌃⇧⌘S").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            if editor.hotkeyUnavailable {
                Text(loc.t("Не удалось включить сочетание. Возможно, оно уже занято.",
                           "Couldn’t enable the shortcut. It may already be in use."))
                    .foregroundStyle(.orange)
            }
            Divider()
            HStack(spacing: 10) {
                Text(loc.t("Папка для сохранения", "Save screenshots to")).fixedSize()
                Spacer(minLength: 0)
                Label(folderName, systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(editor.saveFolder.path)
                Button(loc.t("Выбрать…", "Choose…"), action: chooseFolder)
                    .disabled(editor.busy)
                    .fixedSize()
            }
        }
    }

    private func chooseFolder() {
        guard let window = WindowPresenter.shared.window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = loc.t("Папка для скриншотов", "Screenshot Folder")
        panel.prompt = loc.t("Выбрать", "Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = editor.saveFolder
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let folder = panel.url else { return }
            editor.setSaveFolder(folder)
        }
    }

    private func toolbar(_ doc: ScreenshotDocument) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                tools(doc)
                Spacer(minLength: 0)
                exportButtons
            }
            VStack(spacing: 8) {
                HStack { tools(doc); Spacer(minLength: 0) }
                HStack { Spacer(); exportButtons }
            }
        }
    }

    private func tools(_ doc: ScreenshotDocument) -> some View {
        HStack(spacing: 8) {
            Button(action: editor.capture) {
                Label(loc.t("Новый снимок", "New screenshot"), systemImage: "camera.viewfinder")
                    .labelStyle(.iconOnly)
            }
            .help(loc.t("Новый снимок", "New screenshot"))
            Button(action: editor.beginCrop) {
                Label(loc.t("Обрезать", "Crop"), systemImage: "crop")
            }
            Divider().frame(height: 20)
            Image(systemName: "pencil.tip").foregroundStyle(.red)
                .accessibilityLabel(loc.t("Красный карандаш", "Red pencil"))
            HStack(spacing: 2) {
                ForEach([CGFloat(1.5), 3, 6], id: \.self) { width in
                    let label = width == 3 ? loc.t("Средняя", "Medium") :
                        (width < 3 ? loc.t("Тонкая", "Thin") : loc.t("Толстая", "Thick"))
                    Button { editor.width = width } label: {
                        Circle().fill(.red).frame(width: width * 2, height: width * 2)
                            .frame(width: 26, height: 24)
                            .background(.red.opacity(editor.width == width ? 0.15 : 0),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(label)
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(editor.width == width ? .isSelected : [])
                }
            }
            Divider().frame(height: 20)
            Button(action: editor.undo) { Image(systemName: "arrow.uturn.backward").frame(width: 23, height: 23).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .keyboardShortcut("z")
                .help(loc.t("Отменить (⌘Z)", "Undo (⌘Z)"))
                .disabled(!doc.canUndo)
            Button(action: editor.redo) { Image(systemName: "arrow.uturn.forward").frame(width: 23, height: 23).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .help(loc.t("Повторить (⇧⌘Z)", "Redo (⇧⌘Z)"))
                .disabled(!doc.canRedo)
        }.fixedSize()
    }

    private var exportButtons: some View {
        HStack(spacing: 8) {
            Button(loc.t("Копировать", "Copy"), action: editor.copy)
                .keyboardShortcut("c")
                .help(loc.t("Скопировать снимок с пометками (⌘C)", "Copy screenshot with annotations (⌘C)"))
            Button(loc.t("Сохранить", "Save"), action: editor.save)
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent)
                .help(loc.t("Сохранить в \(folderName) (⌘S)", "Save to \(folderName) (⌘S)"))
                .disabled(!editor.canSave)
        }.fixedSize()
    }

    private func status(_ doc: ScreenshotDocument) -> some View {
        HStack(spacing: 12) {
            let size = editor.cropSelection?.size ?? doc.size
            Text(verbatim: "\(Int(size.width)) × \(Int(size.height)) px").monospacedDigit().fixedSize()
            if editor.cropSelection != nil {
                Text(loc.t("Тяните за углы или перемещайте рамку", "Drag a corner or move the frame"))
            } else if editor.copied {
                Label(loc.t("Скопировано", "Copied"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if let url = editor.savedInCurrentFolder {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                        .lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.link)
                .help(loc.t("Показать в Finder", "Show in Finder"))
            } else {
                Text("PNG · \(folderName)").lineLimit(1).truncationMode(.middle)
                    .help(editor.saveFolder.path)
            }
            Spacer()
            if editor.busy { ProgressView().controlSize(.small) }
            if editor.cropSelection == nil {
                Button(action: editor.clear) { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain)
                    .help(loc.t("Закрыть снимок", "Close screenshot"))
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func warning(_ issue: ScreenshotEditor.Issue) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            switch issue {
            case .permission:
                Text(loc.t("Разрешите запись экрана для MacOS Utilities. Если macOS попросит, перезапустите приложение.",
                           "Allow screen recording for MacOS Utilities. Relaunch the app if prompted."))
                Spacer()
                Button(loc.t("Настройки…", "Settings…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .capture:
                Text(loc.t("Не удалось сделать снимок. Попробуйте ещё раз.",
                           "Couldn’t capture the selection. Please try again."))
            case .copy:
                Text(loc.t("Не удалось скопировать снимок. Попробуйте ещё раз.",
                           "Couldn’t copy the screenshot. Please try again."))
            case .save:
                Text(loc.t("Не удалось сохранить PNG. Проверьте доступ к папке и свободное место или выберите другую папку.",
                           "Couldn’t save the PNG. Check folder access and free space or choose another folder."))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MarkupCanvas: View {
    let document: ScreenshotDocument
    let width: CGFloat
    let append: (PencilStroke) -> Void
    @Binding var crop: CGRect?
    @State private var draft: PencilStroke?

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / document.size.width, proxy.size.height / document.size.height)
            if scale > 0 {
                Image(decorative: document.image, scale: 1)
                    .resizable()
                    .overlay {
                        Canvas { context, _ in
                            context.withCGContext { cg in
                                cg.scaleBy(x: scale, y: scale)
                                document.drawMarks(in: cg)
                                draft?.draw(in: cg)
                            }
                        }
                    }
                    .frame(width: document.size.width * scale, height: document.size.height * scale)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let point = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                            if draft == nil { draft = PencilStroke(width: max(1, width / scale), points: []) }
                            draft?.points.append(point)
                        }
                        .onEnded { value in
                            if var mark = draft {
                                let end = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                                if mark.points.last != end { mark.points.append(end) }
                                append(mark)
                            }
                            draft = nil
                        })
                    .allowsHitTesting(crop == nil)
                    .shadow(color: .black.opacity(0.14), radius: 4, y: 1)
                    .overlay {
                        if let crop {
                            CropOverlay(selection: crop, size: document.size, scale: scale) {
                                self.crop = $0
                            }
                        }
                    }
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
    }
}
