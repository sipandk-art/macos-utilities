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
    let image: CGImage
    private(set) var marks: [PencilStroke] = []
    private(set) var undone: [PencilStroke] = []
    var savedURL: URL?

    init(image: CGImage) { self.image = image }

    var size: CGSize { CGSize(width: image.width, height: image.height) }

    mutating func append(_ mark: PencilStroke) {
        guard !mark.points.isEmpty else { return }
        marks.append(mark)
        undone.removeAll()
        savedURL = nil
    }

    mutating func undo() {
        guard let mark = marks.popLast() else { return }
        undone.append(mark)
        savedURL = nil
    }

    mutating func redo() {
        guard let mark = undone.popLast() else { return }
        marks.append(mark)
        savedURL = nil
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
        for mark in marks { mark.draw(in: context) }
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    func save(in folder: URL, date: Date = Date()) throws -> URL {
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, try render(), nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Screenshot " + formatter.string(from: date)
        var number = 1
        while true {
            let suffix = number == 1 ? "" : " (\(number))"
            let url = folder.appendingPathComponent(name + suffix + ".png")
            do {
                try (png as Data).write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                number += 1
            }
        }
    }
}
