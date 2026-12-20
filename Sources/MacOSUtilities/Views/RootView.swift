import SwiftUI

@MainActor
final class ToolNavigation: ObservableObject {
    @Published var selection: Tool = .inputSource
}

struct RootView: View {
    @ObservedObject var navigation: ToolNavigation
    @StateObject private var keepAwake = KeepAwake.shared
    @StateObject private var loc = Localization.shared
    @StateObject private var autoSwitcher = AutoSwitcher.shared
    @StateObject private var clipboard = ClipboardHistory.shared

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                // Обычный List с тегами, без NavigationLink: колонка деталей
                // строится ниже по selection, отдельный стек навигации не нужен.
                List(selection: $navigation.selection) {
                    Section(loc.t("Утилиты", "Utilities")) {
                        ForEach(Tool.allCases) { tool in
                            row(for: tool).tag(tool)
                        }
                    }
                }
                .listStyle(.sidebar)

                Divider()
                HStack(spacing: 8) {
                    Text("MacOS Utilities \(AppInfo.version)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 4)
                    Picker("", selection: $loc.lang) {
                        ForEach(Lang.allCases) { l in Text(l.label).tag(l) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 76)
                    .help(loc.t("Язык интерфейса", "Interface language"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            // Ширина подобрана под самую длинную строку боковой панели
            // (152 pt у «Caps Lock переключает язык») плюс иконка, отступы
            // и место под точку активного режима — подсказки не обрезаются
            // ни на русском, ни на английском.
            .navigationSplitViewColumnWidth(min: 244, ideal: 244, max: 300)
        } detail: {
            switch navigation.selection {
            case .inputSource: InputSourceView()
            case .autoSwitch:  AutoSwitchView()
            case .clipboard:   ClipboardView()
            case .screenshots: ScreenshotView(editor: .shared)
            case .widgets:     WidgetSettingsView(monitor: .shared)
            case .airdrop:     AirDropView()
            case .keepAwake:   KeepAwakeView()
            }
        }
        .environmentObject(keepAwake)
        .environmentObject(loc)
        .environmentObject(autoSwitcher)
        .environmentObject(clipboard)
    }

    private func row(for tool: Tool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: tool.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tool.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.title(loc)).font(.system(size: 13, weight: .medium))
                Text(tool.blurb(loc))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
            // Зелёная точка: keep-alive виден из любого раздела.
            if tool == .keepAwake && keepAwake.isOn {
                Circle().fill(Color.green).frame(width: 7, height: 7)
            }
        }
        .padding(.vertical, 3)
    }
}
