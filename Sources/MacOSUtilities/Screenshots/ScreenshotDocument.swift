import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Штрихи хранятся в пикселях исходника. Начало координат — левый верхний угол.
struct PencilStroke {
    let width: CGFloat
    var points: [CGPoint]

    func draw(in context: CGContext) {
        guard let first = points.first else { return }
        context.setStrokeColor(red: 0.96, green: 0.13, blue: 0.16, alpha: 1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(width)
        context.beginPath()
        context.move(to: first)
        // Даже один щелчок оставляет точку.
        context.addLine(to: first)
        for point in points.dropFirst() { context.addLine(to: point) }
        context.strokePath()
    }
}

struct ScreenshotDocument {
    private enum Edit {
        case stroke(PencilStroke)
        case crop(CGImage, CGPoint)
    }

    private let original: CGImage
    private var edits: [Edit] = []
    private var undone: [Edit] = []
    var savedURL: URL?

    init(image: CGImage) { original = image }

    // Обрезка не запекает штрихи. Каждая рамка указывает на часть исходника.
    private var frame: (image: CGImage, origin: CGPoint) {
        for case let .crop(image, origin) in edits.reversed() { return (image, origin) }
        return (original, .zero)
    }

    var image: CGImage { frame.image }
    var size: CGSize { CGSize(width: image.width, height: image.height) }
    var canUndo: Bool { !edits.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var marks: [PencilStroke] {
        edits.compactMap { if case let .stroke(mark) = $0 { return mark } else { return nil } }
    }

    private mutating func record(_ edit: Edit) {
        edits.append(edit)
        undone.removeAll()
        savedURL = nil
    }

    mutating func append(_ mark: PencilStroke) {
        guard !mark.points.isEmpty else { return }
        let offset = frame.origin
        let points = mark.points.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
        record(.stroke(PencilStroke(width: mark.width, points: points)))
    }

    mutating func crop(to selection: CGRect) {
        let bounds = CGRect(origin: .zero, size: size)
        let rect = selection.integral.intersection(bounds)
        guard !rect.isEmpty, rect != bounds else { return }
        let offset = frame.origin
        let absolute = rect.offsetBy(dx: offset.x, dy: offset.y)
        guard let cropped = original.cropping(to: absolute) else { return }
        record(.crop(cropped, absolute.origin))
    }

    mutating func undo() {
        guard let edit = edits.popLast() else { return }
        undone.append(edit)
        savedURL = nil
    }

    mutating func redo() {
        guard let edit = undone.popLast() else { return }
        edits.append(edit)
        savedURL = nil
    }

    func drawMarks(in context: CGContext) {
        let offset = frame.origin
        context.saveGState()
        context.translateBy(x: -offset.x, y: -offset.y)
        for mark in marks { mark.draw(in: context) }
        context.restoreGState()
    }

    func render() throws -> CGImage {
        guard !marks.isEmpty else { return image }
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        drawMarks(in: context)
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    func pngData() throws -> Data {
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, try render(), nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }

        return png as Data
    }

    func save(in folder: URL, date: Date = Date()) throws -> URL {
        let png = try pngData()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Screenshot " + formatter.string(from: date)
        var number = 1
        while true {
            let suffix = number == 1 ? "" : " (\(number))"
            let url = folder.appendingPathComponent(name + suffix + ".png")
            do {
                try png.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                number += 1
            }
        }
    }
}
