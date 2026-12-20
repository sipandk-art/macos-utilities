import AppKit
import XCTest
@testable import MacOSUtilities

final class ClipboardMenuTests: XCTestCase {
    @MainActor
    func testMenuNumbersAndShortcuts() async {
        let controller = MenuBarController()
        let entries = (1...20).map {
            ClipItem(id: UUID(), text: "Запись \($0)", date: Date(), app: nil, pinned: $0 == 1)
        }
        let menu = NSMenu()
        controller.addClipboardSection(to: menu, entries: entries)

        // Только заголовок, 15 записей и разделитель.
        XCTAssertEqual(menu.items.count, 17)
        XCTAssertTrue(menu.items.last?.isSeparatorItem == true)
        let rows = menu.items.dropFirst().dropLast()
        XCTAssertEqual(rows.compactMap { $0.representedObject as? UUID }, entries.prefix(15).map(\.id))
        XCTAssertNotNil(rows.first?.image)
        for (index, row) in rows.enumerated() {
            let number = index + 1
            XCTAssertTrue(row.target === controller)
            XCTAssertNotNil(row.action)
            if number <= 9 {
                XCTAssertEqual(row.keyEquivalent, String(number))
                XCTAssertEqual(row.keyEquivalentModifierMask, [])
            } else {
                XCTAssertTrue(row.keyEquivalent.isEmpty)
                if #available(macOS 14, *) {
                    XCTAssertEqual(row.badge?.itemCount, number)
                } else {
                    XCTAssertEqual(row.title, "\(number). Запись \(number)")
                }
            }
        }
    }

    @MainActor
    func testDisabledAndEmptyHistory() async {
        let controller = MenuBarController()
        let disabled = NSMenu()
        controller.addClipboardSection(to: disabled, entries: nil)
        XCTAssertEqual(disabled.items.count, 3)
        XCTAssertNotNil(disabled.item(at: 1)?.action)

        let empty = NSMenu()
        controller.addClipboardSection(to: empty, entries: [])
        XCTAssertEqual(empty.items.count, 3)
        XCTAssertNil(empty.item(at: 1)?.action)
        XCTAssertTrue(empty.items.last?.isSeparatorItem == true)
    }
}
