import AppKit

/// 覆盖在 PDFView 上的透明绘制层：仅在绘图/形状/便签/图章/签名/密文/擦除工具时接收事件
protocol DrawingOverlayDelegate: AnyObject {
    func drawingOverlay(_ overlay: DrawingOverlay, finished points: [CGPoint], tool: AnnotTool)
    func drawingOverlay(_ overlay: DrawingOverlay, tappedAt point: CGPoint, tool: AnnotTool)
    func drawingOverlay(_ overlay: DrawingOverlay, eraseAt point: CGPoint)
}

final class DrawingOverlay: NSView {

    weak var delegate: DrawingOverlayDelegate?
    var tool: AnnotTool = .select
    var strokeColor: NSColor = .systemRed
    var lineWidth: CGFloat = 2

    private var points: [CGPoint] = []
    private var start: CGPoint = .zero
    private var current: CGPoint = .zero
    private var isDragging = false

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        start = p
        current = p
        points = [p]
        isDragging = true
        if tool == .eraser {
            delegate?.drawingOverlay(self, eraseAt: p)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        current = p
        if tool == .ink {
            points.append(p)
        } else if tool == .eraser {
            delegate?.drawingOverlay(self, eraseAt: p)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        current = p
        isDragging = false

        switch tool {
        case .ink:
            delegate?.drawingOverlay(self, finished: points, tool: tool)
        case .line, .arrow:
            delegate?.drawingOverlay(self, finished: [start, current], tool: tool)
        case .square, .circle, .redact:
            let rect = dragRect
            delegate?.drawingOverlay(self, finished: [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY)
            ], tool: tool)
        case .note, .freeText, .stamp, .signature:
            delegate?.drawingOverlay(self, tappedAt: start, tool: tool)
        case .eraser:
            delegate?.drawingOverlay(self, eraseAt: p)
        default:
            break
        }

        points.removeAll()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isDragging else { return }

        if tool == .eraser {
            NSColor.systemRed.withAlphaComponent(0.25).setFill()
            NSColor.systemRed.withAlphaComponent(0.8).setStroke()
            let circle = NSBezierPath(ovalIn: CGRect(x: current.x - 10, y: current.y - 10, width: 20, height: 20))
            circle.fill()
            circle.lineWidth = 1.2
            circle.stroke()
            return
        }

        if tool == .redact {
            NSColor.black.withAlphaComponent(0.65).setFill()
            NSColor.systemRed.setStroke()
            let rectPath = NSBezierPath(rect: dragRect)
            rectPath.fill()
            rectPath.lineWidth = 1.5
            let pattern: [CGFloat] = [5, 3]
            rectPath.setLineDash(pattern, count: 2, phase: 0)
            rectPath.stroke()
            return
        }

        strokeColor.withAlphaComponent(0.85).setStroke()
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        switch tool {
        case .ink:
            guard points.count > 1 else { return }
            path.move(to: points[0])
            for p in points.dropFirst() { path.line(to: p) }
            path.stroke()
        case .line:
            path.move(to: start)
            path.line(to: current)
            path.stroke()
        case .arrow:
            path.move(to: start)
            path.line(to: current)
            path.stroke()
            drawArrowHead(from: start, to: current)
        case .square:
            path.appendRect(dragRect)
            path.stroke()
        case .circle:
            let oval = NSBezierPath(ovalIn: dragRect)
            oval.lineWidth = lineWidth
            oval.stroke()
        default:
            break
        }
    }

    private func drawArrowHead(from p1: CGPoint, to p2: CGPoint) {
        let angle = atan2(p2.y - p1.y, p2.x - p1.x)
        let arrowLen = max(10, lineWidth * 4)
        let spread: CGFloat = .pi / 6
        let a1 = CGPoint(x: p2.x - arrowLen * cos(angle - spread),
                         y: p2.y - arrowLen * sin(angle - spread))
        let a2 = CGPoint(x: p2.x - arrowLen * cos(angle + spread),
                         y: p2.y - arrowLen * sin(angle + spread))
        let head = NSBezierPath()
        head.move(to: p2)
        head.line(to: a1)
        head.line(to: a2)
        head.close()
        strokeColor.withAlphaComponent(0.85).setFill()
        head.fill()
    }

    private var dragRect: CGRect {
        CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
               width: abs(current.x - start.x), height: abs(current.y - start.y))
    }
}
