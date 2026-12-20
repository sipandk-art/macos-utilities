import AppKit
import XCTest
@testable import MacOSUtilities

final class WindowPresenterTests: XCTestCase {
    @MainActor
    func testOpenFromStatusMenu() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACOS_UTILITIES_WINDOW_TEST"] == "1",
                          "Для этой проверки нужен графический сеанс macOS")
        let app = NSApplication.shared
        let presenter = WindowPresenter.shared
        let controller = MenuBarController()
        let menu = controller.makeMenu()
        let title = Localization.shared.t("Открыть окно…", "Open window…")
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == title })
        defer { presenter.window?.close() }

        func open() async throws -> NSWindow {
            XCTAssertTrue(menu.item(at: index)?.target === controller)
            menu.performActionForItem(at: index)
            // Обработчик показывает окно на следующем такте после закрытия меню.
            await nextTurn()
            let window = try XCTUnwrap(presenter.window)
            for _ in 0..<100 {
                if window.isVisible && !window.isMiniaturized { break }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertTrue(window.isVisible)
            XCTAssertFalse(window.isMiniaturized)
            XCTAssertEqual(app.activationPolicy(), .regular)
            return window
        }

        app.setActivationPolicy(.accessory)
        XCTAssertNil(presenter.window)
        let first = try await open()
        let same = try await open()
        XCTAssertTrue(first === same)
        XCTAssertEqual(first.toolbar?.items.first?.itemIdentifier, .toggleSidebar)
        first.close()
        await nextTurn()
        XCTAssertNil(presenter.window)
        XCTAssertEqual(app.activationPolicy(), .accessory)

        let reopened = try await open()
        let minimized = expectation(forNotification: NSWindow.didMiniaturizeNotification,
                                    object: reopened)
        reopened.miniaturize(nil)
        await fulfillment(of: [minimized], timeout: 3)
        XCTAssertTrue(reopened.isMiniaturized)
        let restored = try await open()
        XCTAssertTrue(restored === reopened)

        restored.close()
        presenter.show(tool: .clipboard)
        await nextTurn()
        XCTAssertEqual(presenter.navigation.selection, .clipboard)
        XCTAssertTrue(presenter.window?.isVisible == true)
        XCTAssertEqual(app.activationPolicy(), .regular)

        let widgetsTitle = Localization.shared.t("Лимиты и виджеты…", "Usage and widgets…")
        let widgets = try XCTUnwrap(menu.items.firstIndex { $0.title == widgetsTitle })
        menu.performActionForItem(at: widgets)
        await nextTurn()
        XCTAssertEqual(presenter.navigation.selection, .widgets)
        XCTAssertTrue(presenter.window?.isVisible == true)
    }

    private func nextTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
