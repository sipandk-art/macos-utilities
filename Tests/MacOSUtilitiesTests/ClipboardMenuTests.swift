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
        controller.addClipboardSection(to: menu, entries: entries, hotkeyActive: true)

        XCTAssertEqual(menu.items.count, 11) // Заголовок, девять записей, разделитель.
        XCTAssertTrue(menu.items.first?.attributedTitle?.string.contains("⌃⌘V → 1–9") == true)
        XCTAssertTrue(menu.items.last?.isSeparatorItem == true)
        let rows = menu.items.dropFirst().dropLast()
        XCTAssertEqual(rows.compactMap { $0.representedObject as? UUID }, entries.prefix(9).map(\.id))
        XCTAssertNotNil(rows.first?.image)
        for (index, row) in rows.enumerated() {
            XCTAssertTrue(row.target === controller)
            XCTAssertNotNil(row.action)
            XCTAssertEqual(row.keyEquivalent, String(index + 1))
            XCTAssertEqual(row.keyEquivalentModifierMask, [])
        }

        // Тестовые UUID отсутствуют в истории. Никаких записей в системный буфер.
        for (digit, code) in [29, 18, 19, 20, 21, 23, 22, 26, 28, 25].enumerated() {
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: 0, context: nil, characters: String(digit),
                                       charactersIgnoringModifiers: String(digit), isARepeat: false,
                                       keyCode: UInt16(code))!
            XCTAssertEqual(menu.performKeyEquivalent(with: key), digit != 0)
        }

        let manual = NSMenu()
        controller.addClipboardSection(to: manual, entries: Array(entries.prefix(3)))
        XCTAssertFalse(manual.items[0].title.contains("⌃⌘V"))
        XCTAssertTrue(manual.items[0].title.hasSuffix("1–3"))
        XCTAssertEqual(manual.items[3].keyEquivalent, "3")
    }

    @MainActor
    func testMigrationCountsPinsAndUpdatesFile() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let entries = (1...20).map {
            ClipItem(id: UUID(), text: "Запись \($0)", date: Date(timeIntervalSince1970: Double(100 - $0)),
                     app: nil, pinned: $0 > 18)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(entries).write(to: file)
        let expected = Array(entries.prefix(7)) + entries.suffix(2)
        XCTAssertEqual(ClipboardHistory.load(from: file), expected)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = try decoder.decode([ClipItem].self, from: Data(contentsOf: file))
        XCTAssertEqual(stored, expected)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(ClipboardHistory.load(from: file), expected)

        let updated = ClipboardHistory.inserting("Новая", app: nil, into: stored, limit: ClipboardHistory.capacity)
        XCTAssertEqual(updated.count, 9)
        XCTAssertEqual(updated.first?.text, "Новая")
        XCTAssertEqual(Array(updated.dropFirst()), Array(entries.prefix(6)) + entries.suffix(2))
    }

    @MainActor
    func testNinePinnedEntriesLeaveNoRoomForNewCopies() async {
        let pins = (1...12).map {
            ClipItem(id: UUID(), text: "Запись \($0)", date: Date(), app: nil, pinned: true)
        }
        let kept = ClipboardHistory.trimmed(pins, limit: ClipboardHistory.capacity)
        XCTAssertEqual(kept, Array(pins.prefix(9)))
        XCTAssertEqual(ClipboardHistory.inserting("Новая", app: nil, into: kept, limit: ClipboardHistory.capacity),
                       kept)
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
