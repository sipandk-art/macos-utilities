import AppKit
import ImageIO
import SwiftUI
import XCTest
@testable import MacOSUtilities

final class ScreenshotTests: XCTestCase {
    private let stroke = PencilStroke(width: 4, points: [CGPoint(x: 4, y: 8), CGPoint(x: 42, y: 8)])

    private func fixture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 10))
        return try XCTUnwrap(context.makeImage())
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let sample = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return [data[0], data[1], data[2]]
    }

    private func tempFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func testDefaults() throws -> UserDefaults {
        let suite = "ScreenshotTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor
    func testSaveFolderPersists() async throws {
        let defaults = try testDefaults()
        let editor = ScreenshotEditor(defaults: defaults)
        XCTAssertEqual(editor.saveFolder.path, URL.desktopDirectory.path)
        let folder = try tempFolder().appendingPathComponent("Мои снимки #1", isDirectory: true)
        editor.setSaveFolder(folder)
        let restored = ScreenshotEditor(defaults: defaults)
        XCTAssertEqual(restored.saveFolder.path, folder.path)
        restored.setSaveFolder(.desktopDirectory)
        XCTAssertEqual(ScreenshotEditor(defaults: defaults).saveFolder.path, URL.desktopDirectory.path)
    }

    func testOriginalPixelsAnnotationOrientationAndNoOverwrite() throws {
        var doc = ScreenshotDocument(image: try fixture())
        let folder = try tempFolder()
        let date = Date()
        let original = try doc.save(in: folder, date: date)
        doc.append(stroke)
        doc.append(PencilStroke(width: 5, points: [CGPoint(x: 50, y: 20)]))
        let marked = try doc.save(in: folder, date: date)
        XCTAssertTrue(marked.lastPathComponent.hasSuffix(" (2).png"))
        func load(_ url: URL) throws -> CGImage {
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        let png = try load(marked)
        XCTAssertEqual(png.width, 60)
        XCTAssertEqual(png.height, 40)
        XCTAssertEqual(try pixel(load(original), 20, 8), [255, 255, 255])
        XCTAssertEqual(try pixel(png, 20, 32), [0, 0, 0])
        for (x, y) in [(20, 8), (50, 20)] {
            let rgb = try pixel(png, x, y)
            XCTAssertGreaterThan(rgb[0], 200)
            XCTAssertLessThan(rgb[1], 70)
            XCTAssertLessThan(rgb[2], 70)
        }
    }

    func testUndoAndRedo() throws {
        var doc = ScreenshotDocument(image: try fixture())
        doc.append(stroke)
        doc.savedURL = URL(fileURLWithPath: "/sample.png")
        doc.undo()
        XCTAssertNil(doc.savedURL)
        XCTAssertTrue(doc.marks.isEmpty)
        doc.redo()
        XCTAssertEqual(doc.marks.first?.points, stroke.points)
        doc.undo()
        doc.append(stroke)
        XCTAssertTrue(doc.undone.isEmpty)
    }

    @MainActor
    func testMenuCaptureShortcutsAndCancel() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACOS_UTILITIES_WINDOW_TEST"] == "1",
                          "Для этой проверки нужен графический сеанс macOS")
        _ = NSApplication.shared
        let controller = MenuBarController()
        let title = Localization.shared.t("Сделать скриншот…", "Take a screenshot…")
        let item = try XCTUnwrap(controller.makeMenu().items.first { $0.title == title })
        XCTAssertTrue(item.target === controller)
        XCTAssertNotNil(item.action)

        let presenter = WindowPresenter.shared
        let previous = presenter.navigation.selection
        defer {
            presenter.window?.close()
            presenter.navigation.selection = previous
        }
        let folder = try tempFolder()
        let image = try fixture()
        var captures = 0
        let editor = ScreenshotEditor(authorize: { true }, selectArea: {
            captures += 1
            return captures == 1 ? image : nil
        }, defaults: try testDefaults())
        editor.setSaveFolder(folder)
        func finish() async throws {
            for _ in 0..<150 where editor.busy { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertFalse(editor.busy)
        }
        editor.capture()
        editor.capture()
        try await finish()
        XCTAssertEqual(captures, 1)
        XCTAssertEqual(presenter.navigation.selection, .screenshots)
        let window = try XCTUnwrap(presenter.window)
        let host = NSHostingController(rootView: ScreenshotView(editor: editor).environmentObject(Localization.shared))
        if #available(macOS 14, *) { host.sceneBridgingOptions = [] }
        window.contentViewController = host
        editor.append(stroke)
        func press(_ code: CGKeyCode, shift: Bool = false) async throws {
            try await Task.sleep(nanoseconds: 150_000_000)
            let key = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            key.flags = shift ? [.maskCommand, .maskShift] : [.maskCommand]
            let event = try XCTUnwrap(NSEvent(cgEvent: key))
            XCTAssertTrue(window.performKeyEquivalent(with: event))
        }
        try await press(6)
        XCTAssertEqual(editor.document?.marks.count, 0)
        try await press(6, shift: true)
        XCTAssertEqual(editor.document?.marks.count, 1)
        try await press(1)
        try await finish()
        let saved = try XCTUnwrap(editor.document?.savedURL)
        XCTAssertEqual(saved.deletingLastPathComponent().path, folder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertFalse(editor.canSave)
        editor.capture()
        try await finish()
        XCTAssertEqual(editor.document?.savedURL, saved)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(captures, 2)
        let other = folder.appendingPathComponent("Новая папка", isDirectory: true)
        editor.setSaveFolder(other)
        XCTAssertTrue(editor.canSave)
        editor.save()
        try await finish()
        XCTAssertEqual(editor.issue, .save)
        XCTAssertEqual(editor.document?.savedURL, saved)
        XCTAssertTrue(editor.canSave)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        editor.save()
        try await finish()
        XCTAssertNil(editor.issue)
        let copy = try XCTUnwrap(editor.document?.savedURL)
        XCTAssertEqual(copy.deletingLastPathComponent().path, other.path)
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: copy))
        editor.clear()
        XCTAssertNil(editor.document)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
    }
}
