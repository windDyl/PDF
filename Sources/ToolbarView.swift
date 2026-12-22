import AppKit

enum RibbonTab: String, CaseIterable {
    case home, comment, edit, view, page
    var label: String {
        switch self {
        case .home: return "开始"
        case .comment: return "注释"
        case .edit: return "编辑"
        case .view: return "视图"
        case .page: return "页面"
        }
    }
}

enum ToolbarAction: String {
    case open, save, saveAs, print
    case zoomIn, zoomOut, fitWidth, fitPage, actualSize
    case prevPage, nextPage, rotateLeft, rotateRight
    case toggleSidebar, toggleDarkMode, cycleTheme, clearPage, undoLast, redoLast
    case continuousMode, singlePageMode, twoUpMode, twoUpContinuousMode
    case insertImage, applyRedactions, watermark, removeWatermark, headerFooter, ocrPage
    case insertBlankPage, duplicatePage, deletePage, extractPages, mergePDF, splitPDF
    case exportImages, exportText, encryptPDF, documentInfo
}

final class ToolbarView: NSView {

    var onTool: ((AnnotTool) -> Void)?
    var onAction: ((ToolbarAction) -> Void)?
    var onColor: ((NSColor) -> Void)?
    var onLineWidth: ((CGFloat) -> Void)?
    var onSearch: ((String) -> Void)?

    var activeTool: AnnotTool = .select { didSet { highlightActiveTool() } }
    var activeTab: RibbonTab = .home {
        didSet {
            highlightActiveTab()
            rebuildToolRow()
        }
    }
    var currentColor: NSColor = .systemYellow { didSet { colorWell.color = currentColor } }

    private var cachedCanUndo = false
    private var cachedCanRedo = false
    private var cachedUndoLabel: String?
    private var cachedRedoLabel: String?

    private let tabRow = NSView()
    private let toolRow = NSView()
    private var tabButtons: [NSButton] = []
    private var toolButtons: [NSButton] = []
    let searchField = NSSearchField()
    private let colorWell = NSColorWell()
    private let widthPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var quickUndoButton: NSButton!
    private var quickRedoButton: NSButton!
    private var undoButton: NSButton?
    private var redoButton: NSButton?

    func historyDidChange(canUndo: Bool, canRedo: Bool, undoLabel: String? = nil, redoLabel: String? = nil) {
        cachedCanUndo = canUndo
        cachedCanRedo = canRedo
        cachedUndoLabel = undoLabel
        cachedRedoLabel = redoLabel
        updateHistoryButtons()
    }

    private func updateHistoryButtons() {
        let undoTip = cachedCanUndo
            ? (cachedUndoLabel.map { "撤回：\($0) (⌘Z)" } ?? "撤回上一步 (⌘Z)")
            : "无可撤回的操作 (⌘Z)"
        let redoTip = cachedCanRedo
            ? (cachedRedoLabel.map { "下一步：\($0) (⇧⌘Z)" } ?? "恢复下一步 (⇧⌘Z)")
            : "无可恢复的下一步 (⇧⌘Z)"
        applyHistoryButtonStyle(quickUndoButton, enabled: cachedCanUndo, tooltip: undoTip)
        applyHistoryButtonStyle(quickRedoButton, enabled: cachedCanRedo, tooltip: redoTip)
        applyHistoryButtonStyle(undoButton, enabled: cachedCanUndo, tooltip: undoTip)
        applyHistoryButtonStyle(redoButton, enabled: cachedCanRedo, tooltip: redoTip)
    }

    private func applyHistoryButtonStyle(_ button: NSButton?, enabled: Bool, tooltip: String) {
        guard let button else { return }
        button.isEnabled = enabled
        button.contentTintColor = enabled ? .controlAccentColor : .tertiaryLabelColor
        button.alphaValue = enabled ? 1.0 : 0.38
        button.toolTip = tooltip
    }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        wantsLayer = true
        addSubview(tabRow)
        addSubview(toolRow)

        let open = makeIconButton("folder", tooltip: "打开文件 (⌘O)")
        open.identifier = NSUserInterfaceItemIdentifier(ToolbarAction.open.rawValue)
        open.frame = NSRect(x: 12, y: 3, width: 26, height: 26)
        tabRow.addSubview(open)

        let save = makeIconButton("square.and.arrow.down", tooltip: "保存 (⌘S)")
        save.identifier = NSUserInterfaceItemIdentifier(ToolbarAction.save.rawValue)
        save.frame = NSRect(x: 42, y: 3, width: 26, height: 26)
        tabRow.addSubview(save)

        let saveAs = makeIconButton("square.and.arrow.down.on.square", tooltip: "另存为 (⇧⌘S)")
        saveAs.identifier = NSUserInterfaceItemIdentifier(ToolbarAction.saveAs.rawValue)
        saveAs.frame = NSRect(x: 72, y: 3, width: 26, height: 26)
        tabRow.addSubview(saveAs)

        let sep = NSView(frame: NSRect(x: 103, y: 6, width: 1, height: 20))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
        tabRow.addSubview(sep)

        quickUndoButton = makeQuickHistoryButton(
            action: .undoLast, symbol: "arrow.uturn.backward", title: "撤回",
            frame: NSRect(x: 110, y: 3, width: 58, height: 26)
        )
        tabRow.addSubview(quickUndoButton)

        quickRedoButton = makeQuickHistoryButton(
            action: .redoLast, symbol: "arrow.uturn.forward", title: "下一步",
            frame: NSRect(x: 172, y: 3, width: 68, height: 26)
        )
        tabRow.addSubview(quickRedoButton)

        for (i, tab) in RibbonTab.allCases.enumerated() {
            let b = NSButton(title: tab.label, target: self, action: #selector(tabTapped(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(tab.rawValue)
            b.bezelStyle = .rounded
            b.font = .systemFont(ofSize: 12, weight: .medium)
            b.frame = NSRect(x: 250 + i * 58, y: 3, width: 54, height: 26)
            tabButtons.append(b)
            tabRow.addSubview(b)
        }

        searchField.placeholderString = "搜索文本… (⌘F)"
        searchField.font = .systemFont(ofSize: 12)
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        tabRow.addSubview(searchField)

        colorWell.frame = NSRect(x: 0, y: 0, width: 30, height: 22)
        colorWell.color = currentColor
        colorWell.target = self
        colorWell.action = #selector(colorChanged(_:))

        widthPopup.frame = NSRect(x: 0, y: 0, width: 64, height: 22)
        for w in ["1", "2", "3", "5", "8"] { widthPopup.addItem(withTitle: w) }
        widthPopup.selectItem(withTitle: "2")
        widthPopup.target = self
        widthPopup.action = #selector(widthChanged(_:))

        highlightActiveTab()
        rebuildToolRow()
        updateHistoryButtons()
    }

    private func makeQuickHistoryButton(action: ToolbarAction, symbol: String, title: String, frame: NSRect) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(buttonTapped(_:)))
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        b.imagePosition = .imageLeading
        b.bezelStyle = .rounded
        b.font = .systemFont(ofSize: 11, weight: .medium)
        b.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
        b.frame = frame
        return b
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        tabRow.frame = NSRect(x: 0, y: bounds.height - 32, width: w, height: 32)
        toolRow.frame = NSRect(x: 0, y: 0, width: w, height: max(0, bounds.height - 32))
        searchField.frame = NSRect(x: max(548, w - 232), y: 3, width: 220, height: 24)
        layoutToolRow()
    }

    // MARK: - 工具行构建

    private func rebuildToolRow() {
        toolRow.subviews.forEach { $0.removeFromSuperview() }
        toolButtons.removeAll()
        undoButton = nil
        redoButton = nil

        switch activeTab {
        case .home:
            addTool(.select, .highlight, .underline, .strikeOut, .ink, .note, .stamp, .signature, .eraser)
            undoButton = addAction(.undoLast, symbol: "arrow.uturn.backward", title: "撤回")
            redoButton = addAction(.redoLast, symbol: "arrow.uturn.forward", title: "下一步")
            updateHistoryButtons()
            addAction(.clearPage, symbol: "trash", title: "清页")
        case .comment:
            addTool(.highlight, .underline, .strikeOut, .ink, .line, .arrow, .square, .circle, .note, .freeText, .stamp, .signature, .eraser)
            toolRow.addSubview(colorWell)
            toolRow.addSubview(widthPopup)
        case .edit:
            addTool(.textEdit, .freeText, .select, .redact)
            addAction(.applyRedactions, symbol: "checkmark.shield", title: "应用密文")
            addAction(.insertImage, symbol: "photo.badge.plus", title: "插入图片")
            addAction(.watermark, symbol: "drop", title: "水印")
            addAction(.removeWatermark, symbol: "drop.triangle", title: "去水印")
            addAction(.headerFooter, symbol: "doc.plaintext", title: "页眉页脚")
            addAction(.ocrPage, symbol: "text.viewfinder", title: "OCR识别")
            toolRow.addSubview(colorWell)
        case .view:
            addAction(.zoomIn, symbol: "plus.magnifyingglass", title: "放大")
            addAction(.zoomOut, symbol: "minus.magnifyingglass", title: "缩小")
            addAction(.fitWidth, symbol: "arrow.left.and.right", title: "适宽")
            addAction(.fitPage, symbol: "aspectratio", title: "适页")
            addAction(.actualSize, symbol: "1.magnifyingglass", title: "100%")
            addAction(.singlePageMode, symbol: "square", title: "单页")
            addAction(.continuousMode, symbol: "rectangle.stack", title: "连续")
            addAction(.twoUpMode, symbol: "book", title: "双页")
            addAction(.twoUpContinuousMode, symbol: "books.vertical", title: "双页连续")
            addAction(.toggleSidebar, symbol: "sidebar.left", title: "侧栏")
            addAction(.cycleTheme, symbol: "moon.stars", title: "主题")
        case .page:
            addAction(.rotateLeft, symbol: "rotate.left", title: "左旋")
            addAction(.rotateRight, symbol: "rotate.right", title: "右旋")
            addAction(.insertBlankPage, symbol: "doc.badge.plus", title: "空白页")
            addAction(.duplicatePage, symbol: "plus.square.on.square", title: "复制页")
            addAction(.deletePage, symbol: "minus.square", title: "删除页")
            addAction(.extractPages, symbol: "doc.on.doc", title: "提取页")
            addAction(.mergePDF, symbol: "rectangle.compress.vertical", title: "合并PDF")
            addAction(.splitPDF, symbol: "scissors", title: "拆分PDF")
            addAction(.exportImages, symbol: "photo.on.rectangle", title: "导图片")
            addAction(.exportText, symbol: "doc.text", title: "导文本")
            addAction(.encryptPDF, symbol: "lock.doc", title: "加密")
            addAction(.documentInfo, symbol: "info.circle", title: "属性")
        }
        layoutToolRow()
        highlightActiveTool()
    }

    private func addTool(_ tools: AnnotTool...) {
        for tool in tools {
            let b = NSButton(title: tool.label, target: self, action: #selector(buttonTapped(_:)))
            b.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.label)
                ?? NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
            b.imagePosition = .imageAbove
            b.isBordered = false
            b.bezelStyle = .rounded
            b.font = .systemFont(ofSize: 10)
            b.imageScaling = .scaleProportionallyDown
            b.identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
            b.toolTip = tool.label
            toolButtons.append(b)
            toolRow.addSubview(b)
        }
    }

    @discardableResult
    private func addAction(_ action: ToolbarAction, symbol: String, title: String) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(buttonTapped(_:)))
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        b.imagePosition = .imageAbove
        b.isBordered = false
        b.bezelStyle = .rounded
        b.font = .systemFont(ofSize: 10)
        b.imageScaling = .scaleProportionallyDown
        b.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
        b.toolTip = title
        toolButtons.append(b)
        toolRow.addSubview(b)
        return b
    }

    private func layoutToolRow() {
        let w = toolRow.bounds.width
        let rightReserve: CGFloat = (widthPopup.superview === toolRow) ? 116 : ((colorWell.superview === toolRow) ? 50 : 12)
        let availW = max(100, w - rightReserve - 10)
        let count = max(1, toolButtons.count)
        let itemW = min(64, max(48, floor(availW / CGFloat(count))))
        let itemH: CGFloat = 52
        var x: CGFloat = 8
        let y: CGFloat = max(2, (toolRow.bounds.height - itemH) / 2)

        for b in toolButtons {
            b.frame = NSRect(x: x, y: y, width: itemW, height: itemH)
            x += itemW
        }
        if colorWell.superview === toolRow {
            let cx = widthPopup.superview === toolRow ? w - 108 : w - 42
            colorWell.frame = NSRect(x: cx, y: 16, width: 30, height: 22)
        }
        if widthPopup.superview === toolRow {
            widthPopup.frame = NSRect(x: w - 72, y: 16, width: 64, height: 22)
        }
    }

    private func highlightActiveTab() {
        for b in tabButtons {
            let active = b.identifier?.rawValue == activeTab.rawValue
            b.contentTintColor = active ? .controlAccentColor : .labelColor
        }
    }

    private func highlightActiveTool() {
        for b in toolButtons {
            guard let id = b.identifier?.rawValue, let tool = AnnotTool(rawValue: id) else { continue }
            let active = tool == activeTool
            b.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        }
    }

    private func makeIconButton(_ symbol: String, tooltip: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)!
        let b = NSButton(image: image, target: self, action: #selector(buttonTapped(_:)))
        b.isBordered = false
        b.bezelStyle = .rounded
        b.toolTip = tooltip
        return b
    }

    // MARK: - 事件

    @objc private func buttonTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if let tool = AnnotTool(rawValue: id) {
            onTool?(tool)
        } else if let action = ToolbarAction(rawValue: id) {
            onAction?(action)
        }
    }

    @objc private func tabTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let tab = RibbonTab(rawValue: id) else { return }
        activeTab = tab
    }

    @objc private func colorChanged(_ sender: NSColorWell) {
        currentColor = sender.color
        onColor?(sender.color)
    }

    @objc private func widthChanged(_ sender: NSPopUpButton) {
        onLineWidth?(CGFloat(Int(sender.titleOfSelectedItem ?? "2") ?? 2))
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        onSearch?(sender.stringValue)
    }

    // MARK: - 自动化 UI Mock 交互模拟接口

    var isUndoEnabled: Bool { quickUndoButton.isEnabled }
    var isRedoEnabled: Bool { quickRedoButton.isEnabled }
    var isUndoHighlighted: Bool {
        quickUndoButton.isEnabled && quickUndoButton.alphaValue > 0.9 && quickUndoButton.contentTintColor == .controlAccentColor
    }
    var isRedoHighlighted: Bool {
        quickRedoButton.isEnabled && quickRedoButton.alphaValue > 0.9 && quickRedoButton.contentTintColor == .controlAccentColor
    }
    var isQuickUndoVisible: Bool { quickUndoButton.superview === tabRow && !quickUndoButton.isHidden }
    var isQuickRedoVisible: Bool { quickRedoButton.superview === tabRow && !quickRedoButton.isHidden }

    func simulateClickQuickUndo() {
        guard quickUndoButton.isEnabled else { return }
        buttonTapped(quickUndoButton)
    }

    func simulateClickQuickRedo() {
        guard quickRedoButton.isEnabled else { return }
        buttonTapped(quickRedoButton)
    }

    func simulateClickTool(_ tool: AnnotTool) {
        onTool?(tool)
    }

    func simulateClickAction(_ action: ToolbarAction) {
        onAction?(action)
    }

    func simulateColorChange(_ color: NSColor) {
        colorWell.color = color
        colorChanged(colorWell)
    }

    func simulateLineWidthChange(_ width: String) {
        widthPopup.selectItem(withTitle: width)
        widthChanged(widthPopup)
    }

    func simulateSearch(_ query: String) {
        searchField.stringValue = query
        searchChanged(searchField)
    }
}
