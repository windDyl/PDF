import AppKit
import PDFKit

/// PDFView 子类：整合文本选择标注、绘制层、选中拖拽移动、Delete 删除、双击编辑、右键菜单
final class AnnotatablePDFView: PDFView {

    var currentTool: AnnotTool = .select { didSet { applyTool() } }
    var strokeColor: NSColor = .systemYellow { didSet { applyTool() } }
    var inkColor: NSColor = .systemRed { didSet { applyTool() } }
    var lineWidth: CGFloat = 2 { didSet { applyTool() } }

    /// 当前选中的标注（用于拖拽移动或 Delete 键删除）
    private(set) var selectedAnnotation: PDFAnnotation?
    private weak var selectedAnnotationPage: PDFPage?
    private var draggingAnnotation = false
    private var dragStartPagePoint: CGPoint = .zero
    private var dragOriginalBounds: CGRect = .zero

    private let overlay = DrawingOverlay(frame: .zero)
    private var annotationChangeObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        if let obs = annotationChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func setup() {
        wantsLayer = true
        overlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlay.topAnchor.constraint(equalTo: topAnchor),
            overlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        overlay.delegate = self
        annotationChangeObserver = NotificationCenter.default.addObserver(
            forName: .annotationDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, let sel = self.selectedAnnotation else { return }
            let stillExists = self.selectedAnnotationPage?.annotations.contains(where: { $0 === sel }) == true
            if !stillExists {
                self.clearSelectedAnnotation()
            }
        }
        applyTool()
    }

    private func applyTool() {
        overlay.tool = currentTool
        overlay.strokeColor = (currentTool == .ink || currentTool == .line || currentTool == .arrow)
            ? inkColor : strokeColor
        overlay.lineWidth = lineWidth
        overlay.isHidden = currentTool.usesTextSelection
        if currentTool != .select {
            clearSelectedAnnotation()
        }
    }

    func clearSelectedAnnotation() {
        selectedAnnotation = nil
        selectedAnnotationPage = nil
        draggingAnnotation = false
        setNeedsDisplay(bounds)
    }

    /// 供键盘与自动化 Mock 测试删除当前选中标注
    @discardableResult
    func deleteSelectedAnnotation() -> Bool {
        guard let annot = selectedAnnotation, let page = selectedAnnotationPage else { return false }
        AnnotationManager.shared.remove(annot, from: page)
        clearSelectedAnnotation()
        return true
    }

    override func draw(_ page: PDFPage, to context: CGContext) {
        super.draw(page, to: context)
        if let sel = selectedAnnotation, selectedAnnotationPage === page,
           page.annotations.contains(where: { $0 === sel }) {
            context.saveGState()
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1.5)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(sel.bounds.insetBy(dx: -2, dy: -2))
            context.restoreGState()
        }
    }

    // MARK: - 键盘删除选中标注

    override func keyDown(with event: NSEvent) {
        // Backspace (51) or Forward Delete (117)
        if (event.keyCode == 51 || event.keyCode == 117), deleteSelectedAnnotation() {
            return
        }
        if event.keyCode == 53 { // Escape 返回选择工具
            currentTool = .select
            clearSelectedAnnotation()
            NotificationCenter.default.post(name: .toolChanged, object: AnnotTool.select)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - 选择模式：双击编辑 / 单击选中标注 / 拖拽移动标注

    override func mouseDown(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        if currentTool == .select, let page = page(for: viewPoint, nearest: true) {
            let pagePoint = convert(viewPoint, to: page)

            if event.clickCount == 2,
               let annot = AnnotationManager.shared.editableAnnotation(at: pagePoint, on: page) {
                NotificationCenter.default.post(
                    name: .editAnnotationRequested, object: annot, userInfo: ["page": page]
                )
                return
            }

            // 单击命中可移动标注（非高亮/下划线/删除线等文本流标注，或按住 Option 时也可拖）
            if let hit = AnnotationManager.shared.hitTestAnnotation(at: pagePoint, on: page) {
                let movableTypes: Set<String> = ["FreeText", "Text", "Stamp", "Square", "Circle", "Ink", "Line"]
                if let type = hit.type, movableTypes.contains(type) {
                    selectedAnnotation = hit
                    selectedAnnotationPage = page
                    draggingAnnotation = true
                    dragStartPagePoint = pagePoint
                    dragOriginalBounds = hit.bounds
                    window?.makeFirstResponder(self)
                    setNeedsDisplay(bounds)
                    return
                }
            }
            clearSelectedAnnotation()
        }
        super.mouseDown(with: event)
        // macOS PDFView 拖拽选区时可能在 super.mouseDown 内部事件循环中消耗掉 leftMouseUp，
        // 若返回时左键已松开且已有选区，则立即触发编辑/标注动作
        if currentTool.usesTextSelection, currentTool != .select,
           (NSEvent.pressedMouseButtons & 1) == 0 {
            triggerSelectionToolIfNeeded()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if draggingAnnotation, let annot = selectedAnnotation, let page = selectedAnnotationPage {
            let viewPoint = convert(event.locationInWindow, from: nil)
            let pagePoint = convert(viewPoint, to: page)
            let dx = pagePoint.x - dragStartPagePoint.x
            let dy = pagePoint.y - dragStartPagePoint.y
            annot.bounds = dragOriginalBounds.offsetBy(dx: dx, dy: dy)
            setNeedsDisplay(bounds)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if draggingAnnotation, let annot = selectedAnnotation, let page = selectedAnnotationPage {
            draggingAnnotation = false
            let movedDx = annot.bounds.origin.x - dragOriginalBounds.origin.x
            let movedDy = annot.bounds.origin.y - dragOriginalBounds.origin.y
            if abs(movedDx) > 1 || abs(movedDy) > 1 {
                // 先回滚到原位，通过 AnnotationManager 正式记录撤销快照并应用位移
                annot.bounds = dragOriginalBounds
                AnnotationManager.shared.moveAnnotation(annot, by: CGPoint(x: movedDx, y: movedDy), on: page)
                setNeedsDisplay(bounds)
            }
            return
        }

        super.mouseUp(with: event)
        triggerSelectionToolIfNeeded()
    }

    /// 针对当前已选中的文本立即触发「编辑文本」或「高亮/下划线/删除线」（先复制再清选区，避免重复弹窗）
    func triggerSelectionToolIfNeeded() {
        guard currentTool.usesTextSelection, currentTool != .select else { return }
        guard let rawSelection = self.currentSelection,
              let text = rawSelection.string,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let selection = rawSelection.copy() as! PDFSelection
        self.clearSelection()

        if currentTool == .textEdit {
            NotificationCenter.default.post(name: .editTextRequested, object: selection)
        } else {
            _ = AnnotationManager.shared.addTextMarkup(currentTool, selection: selection, color: strokeColor)
        }
    }

    // MARK: - 右键快捷菜单

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let viewPoint = convert(event.locationInWindow, from: nil)
        let clickedPage = page(for: viewPoint, nearest: true)
        let pagePoint = clickedPage.map { convert(viewPoint, to: $0) }

        if let selection = currentSelection, let text = selection.string, !text.isEmpty {
            let copyItem = NSMenuItem(title: "复制选中文本", action: #selector(copy(_:)), keyEquivalent: "")
            menu.addItem(copyItem)

            let hlItem = NSMenuItem(title: "高亮选中文本", action: #selector(ctxHighlight(_:)), keyEquivalent: "")
            hlItem.target = self
            menu.addItem(hlItem)

            let editItem = NSMenuItem(title: "编辑选中文本…", action: #selector(ctxEditText(_:)), keyEquivalent: "")
            editItem.target = self
            menu.addItem(editItem)
            menu.addItem(NSMenuItem.separator())
        }

        if let page = clickedPage, let pt = pagePoint,
           let hit = AnnotationManager.shared.hitTestAnnotation(at: pt, on: page) {
            let delAnnot = NSMenuItem(title: "删除此处标注", action: #selector(ctxDeleteAnnotation(_:)), keyEquivalent: "")
            delAnnot.target = self
            delAnnot.representedObject = [page, hit]
            menu.addItem(delAnnot)
            menu.addItem(NSMenuItem.separator())
        }

        let noteItem = NSMenuItem(title: "在此处添加便签…", action: #selector(ctxAddNote(_:)), keyEquivalent: "")
        noteItem.target = self
        if let page = clickedPage, let pt = pagePoint {
            noteItem.representedObject = [page, NSValue(point: pt)]
        }
        menu.addItem(noteItem)

        let ocrItem = NSMenuItem(title: "OCR 识别当前页文字…", action: #selector(ctxOCRPage(_:)), keyEquivalent: "")
        ocrItem.target = self
        menu.addItem(ocrItem)

        menu.addItem(NSMenuItem.separator())

        let rotRight = NSMenuItem(title: "向右旋转当前页", action: #selector(ctxRotateRight(_:)), keyEquivalent: "")
        rotRight.target = self
        menu.addItem(rotRight)

        let insertBlank = NSMenuItem(title: "在当前页后插入空白页", action: #selector(ctxInsertBlank(_:)), keyEquivalent: "")
        insertBlank.target = self
        menu.addItem(insertBlank)

        return menu
    }

    @objc private func ctxHighlight(_ sender: Any?) {
        guard let selection = currentSelection else { return }
        _ = AnnotationManager.shared.addTextMarkup(.highlight, selection: selection, color: strokeColor)
        clearSelection()
    }

    @objc private func ctxEditText(_ sender: Any?) {
        guard let selection = currentSelection else { return }
        NotificationCenter.default.post(name: .editTextRequested, object: selection)
    }

    @objc private func ctxDeleteAnnotation(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any],
              let page = pair.first as? PDFPage,
              let annot = pair.last as? PDFAnnotation else { return }
        if selectedAnnotation === annot {
            clearSelectedAnnotation()
        }
        AnnotationManager.shared.remove(annot, from: page)
        setNeedsDisplay(bounds)
    }

    @objc private func ctxAddNote(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any],
              let page = pair.first as? PDFPage,
              let pt = (pair.last as? NSValue)?.pointValue else { return }
        NotificationCenter.default.post(name: .addNoteRequested, object: nil,
                                        userInfo: ["page": page, "point": pt])
    }

    @objc private func ctxOCRPage(_ sender: Any?) {
        NotificationCenter.default.post(name: .pageActionRequested, object: "ocrCurrentPage")
    }

    @objc private func ctxRotateRight(_ sender: Any?) {
        NotificationCenter.default.post(name: .pageActionRequested, object: "rotateRight")
    }

    @objc private func ctxInsertBlank(_ sender: Any?) {
        NotificationCenter.default.post(name: .pageActionRequested, object: "insertBlankAfter")
    }
}

// MARK: - DrawingOverlayDelegate

extension AnnotatablePDFView: DrawingOverlayDelegate {

    func drawingOverlay(_ overlay: DrawingOverlay, finished points: [CGPoint], tool: AnnotTool) {
        guard let first = points.first, let page = page(for: first, nearest: true) else { return }
        let pagePoints = points.map { convert($0, to: page) }

        switch tool {
        case .ink:
            _ = AnnotationManager.shared.addInk(page: page, points: pagePoints,
                                                 color: inkColor, width: lineWidth)
        case .line, .arrow:
            guard pagePoints.count >= 2 else { return }
            _ = AnnotationManager.shared.addLine(page: page, start: pagePoints[0], end: pagePoints[1],
                                                 color: inkColor, width: lineWidth, isArrow: tool == .arrow)
        case .square, .circle:
            guard pagePoints.count >= 2 else { return }
            let a = pagePoints[0], b = pagePoints[1]
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(b.x - a.x), height: abs(b.y - a.y))
            _ = AnnotationManager.shared.addShape(page: page, rect: rect, tool: tool, color: strokeColor)
        case .redact:
            guard pagePoints.count >= 2 else { return }
            let a = pagePoints[0], b = pagePoints[1]
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(b.x - a.x), height: abs(b.y - a.y))
            _ = AnnotationManager.shared.addRedaction(page: page, rect: rect)
        default:
            break
        }
        setNeedsDisplay(bounds)
    }

    func drawingOverlay(_ overlay: DrawingOverlay, tappedAt point: CGPoint, tool: AnnotTool) {
        guard let page = page(for: point, nearest: true) else { return }
        let pagePoint = convert(point, to: page)

        switch tool {
        case .note:
            NotificationCenter.default.post(
                name: .addNoteRequested, object: nil,
                userInfo: ["page": page, "point": pagePoint]
            )
        case .freeText:
            NotificationCenter.default.post(
                name: .addFreeTextRequested, object: nil,
                userInfo: ["page": page, "point": pagePoint]
            )
        case .stamp:
            NotificationCenter.default.post(
                name: .addStampRequested, object: nil,
                userInfo: ["page": page, "point": pagePoint]
            )
        case .signature:
            NotificationCenter.default.post(
                name: .addSignatureRequested, object: nil,
                userInfo: ["page": page, "point": pagePoint]
            )
        default:
            break
        }
    }

    func drawingOverlay(_ overlay: DrawingOverlay, eraseAt point: CGPoint) {
        guard let page = page(for: point, nearest: true) else { return }
        let pagePoint = convert(point, to: page)
        if AnnotationManager.shared.eraseAnnotation(at: pagePoint, on: page) {
            setNeedsDisplay(bounds)
        }
    }
}
