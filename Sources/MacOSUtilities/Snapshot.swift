import AppKit
import SwiftUI

/// Режим `--snapshot <папка>`: приложение отрисовывает каждый раздел в PNG
/// и завершается. Нужен для ревью вёрстки без ручного открытия окна —
/// на обычный запуск не влияет.
///
/// Рисуется именно содержимое раздела: боковая панель — системный List,
/// её вид задаёт macOS, а проверять надо свою вёрстку карточек.
enum Snapshot {

    static var isRequested: Bool { CommandLine.arguments.contains("--snapshot") }
    static var isMeasureRequested: Bool { CommandLine.arguments.contains("--measure") }

    /// `--measure`: печатает идеальную высоту каждого раздела при заданной ширине.
    /// По самому высокому и выставлен размер окна по умолчанию, чтобы в исходном
    /// состоянии не появлялась вертикальная прокрутка.
    static func measure() {
        Task { @MainActor in
            let width = CommandLine.arguments
                .drop(while: { $0 != "--measure" }).dropFirst().first
                .flatMap(Double.init) ?? 668
            let keepAwake = KeepAwake()
            keepAwake.refreshDisplaySleep()
            let loc = Localization.shared
            let inputTool = ScriptTool(scriptName: "input-source-fix",
                                       scriptTitle: "input-source-fix.sh")
            let airdropTool = ScriptTool(scriptName: "airdrop-fix",
                                         scriptTitle: "airdrop-fix.sh")
            await inputTool.check()
            await airdropTool.check()
            ClipboardHistory.shared.useSampleItems()

            for tool in Tool.allCases {
                let page = pageView(tool, inputTool: inputTool, airdropTool: airdropTool)
                    .environmentObject(keepAwake)
                    .environmentObject(loc)
                    .environmentObject(AutoSwitcher.shared)
                    .environmentObject(ClipboardHistory.shared)
                    .environment(\.snapshotMode, true)
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                let renderer = ImageRenderer(content: page)
                renderer.scale = 1
                let h = renderer.nsImage?.size.height ?? 0
                print("\(tool.rawValue): \(Int(h.rounded()))")
            }
            NSApp.terminate(nil)
        }
    }

    static func run() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else {
            NSApp.terminate(nil); return
        }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // ImageRenderer не запускает .task, поэтому диагностику прогоняем сами
        // и отдаём разделам уже заполненный ScriptTool — иначе на снимке
        // остался бы бесконечный «Проверяю систему…».
        Task { @MainActor in
            let keepAwake = KeepAwake()
            keepAwake.refreshDisplaySleep()
            let loc = Localization.shared

            let inputTool = ScriptTool(scriptName: "input-source-fix",
                                       scriptTitle: "input-source-fix.sh")
            let airdropTool = ScriptTool(scriptName: "airdrop-fix",
                                         scriptTitle: "airdrop-fix.sh")
            await inputTool.check()
            await airdropTool.check()
            ClipboardHistory.shared.useSampleItems()

            for tool in Tool.allCases {
                let page = pageView(tool, inputTool: inputTool, airdropTool: airdropTool)
                    .environmentObject(keepAwake)
                    .environmentObject(loc)
                    .environmentObject(AutoSwitcher.shared)
                    .environmentObject(ClipboardHistory.shared)
                    .environment(\.snapshotMode, true)
                    .frame(width: 660, height: 780)
                let file = dir.appendingPathComponent("\(tool.rawValue).png")
                if tool == .widgets {
                    writeControls(page, to: file)
                } else {
                    write(page, to: file)
                }
            }
            // Второй кадр keep-alive — во включённом состоянии.
            keepAwake.enable()
            write(KeepAwakeView().environmentObject(keepAwake).environmentObject(loc)
                    .environmentObject(AutoSwitcher.shared)
                    .environmentObject(ClipboardHistory.shared)
                    .environment(\.snapshotMode, true).frame(width: 660, height: 780),
                  to: dir.appendingPathComponent("keepAwake-on.png"))
            keepAwake.disable()
            NSApp.terminate(nil)
        }
    }

    @ViewBuilder @MainActor
    private static func pageView(_ tool: Tool,
                                 inputTool: ScriptTool,
                                 airdropTool: ScriptTool) -> some View {
        switch tool {
        case .inputSource: InputSourceView(tool: inputTool)
        case .autoSwitch:  AutoSwitchView()
        case .clipboard:   ClipboardView()
        case .screenshots: ScreenshotView(editor: .shared)
        case .widgets:     WidgetSettingsView(monitor: .shared)
        case .airdrop:     AirDropView(tool: airdropTool)
        case .keepAwake:   KeepAwakeView()
        }
    }

    @MainActor
    private static func writeControls<V: View>(_ view: V, to url: URL) {
        // ImageRenderer заменяет нативные Menu, Toggle и Stepper заглушками.
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    @MainActor
    private static func write<V: View>(_ view: V, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("не удалось отрисовать \(url.lastPathComponent)\n".utf8))
            return
        }
        try? png.write(to: url)
        FileHandle.standardError.write(Data("снято: \(url.lastPathComponent)\n".utf8))
    }
}
