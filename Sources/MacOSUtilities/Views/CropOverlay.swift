import SwiftUI

/// Рамка хранится в пикселях снимка, а не в координатах окна.
enum CropHandle {
    case topLeft, topRight, bottomLeft, bottomRight, move

    var left: Bool { self == .topLeft || self == .bottomLeft }
    var top: Bool { self == .topLeft || self == .topRight }

    func adjusted(_ initial: CGRect, by delta: CGSize, in size: CGSize, minimum: CGFloat) -> CGRect {
        let dx = delta.width.rounded()
        let dy = delta.height.rounded()
        if self == .move {
            return CGRect(x: min(max(0, initial.minX + dx), size.width - initial.width),
                          y: min(max(0, initial.minY + dy), size.height - initial.height),
                          width: initial.width, height: initial.height)
        }
        let w = min(initial.width, minimum)
        let h = min(initial.height, minimum)
        let x1 = left ? min(max(0, initial.minX + dx), initial.maxX - w) : initial.minX
        let y1 = top ? min(max(0, initial.minY + dy), initial.maxY - h) : initial.minY
        let x2 = left ? initial.maxX : max(min(size.width, initial.maxX + dx), initial.minX + w)
        let y2 = top ? initial.maxY : max(min(size.height, initial.maxY + dy), initial.minY + h)
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }
}

struct CropOverlay: View {
    let selection: CGRect
    let size: CGSize
    let scale: CGFloat
    let update: (CGRect) -> Void
    @State private var initial: CGRect?

    var body: some View {
        let rect = selection.applying(CGAffineTransform(scaleX: scale, y: scale))
        ZStack(alignment: .topLeading) {
            Canvas { context, canvasSize in
                var shade = Path(CGRect(origin: .zero, size: canvasSize))
                shade.addRect(rect)
                context.fill(shade, with: .color(.black.opacity(0.52)), style: FillStyle(eoFill: true))
                var grid = Path()
                for fraction: CGFloat in [1.0 / 3, 2.0 / 3] {
                    let x = rect.minX + rect.width * fraction
                    let y = rect.minY + rect.height * fraction
                    grid.move(to: CGPoint(x: x, y: rect.minY))
                    grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                    grid.move(to: CGPoint(x: rect.minX, y: y))
                    grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                context.stroke(grid, with: .color(.white.opacity(0.65)), lineWidth: 0.75)
                context.stroke(Path(rect), with: .color(.black.opacity(0.5)), lineWidth: 2)
                context.stroke(Path(rect), with: .color(.white), lineWidth: 1)
            }
            Color.clear
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .gesture(drag(.move))
                .position(x: rect.midX, y: rect.midY)
            ForEach([CropHandle.topLeft, .topRight, .bottomLeft, .bottomRight], id: \.self) { corner in
                Path { path in
                    path.move(to: CGPoint(x: 25, y: 13))
                    path.addLine(to: CGPoint(x: 13, y: 13))
                    path.addLine(to: CGPoint(x: 13, y: 25))
                }
                .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .black, radius: 1.5)
                .frame(width: 26, height: 26)
                .scaleEffect(x: corner.left ? 1 : -1, y: corner.top ? 1 : -1)
                .contentShape(Rectangle())
                .gesture(drag(corner))
                .position(x: corner.left ? rect.minX : rect.maxX, y: corner.top ? rect.minY : rect.maxY)
            }
        }
        .coordinateSpace(name: "crop")
    }

    private func drag(_ handle: CropHandle) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("crop"))
            .onChanged { value in
                let start = initial ?? selection
                initial = start
                update(adjusted(handle, start, value.translation))
            }
            .onEnded { value in
                if let initial { update(adjusted(handle, initial, value.translation)) }
                initial = nil
            }
    }

    private func adjusted(_ handle: CropHandle, _ start: CGRect, _ translation: CGSize) -> CGRect {
        let delta = CGSize(width: translation.width / scale, height: translation.height / scale)
        return handle.adjusted(start, by: delta, in: size, minimum: ceil(28 / scale))
    }
}
