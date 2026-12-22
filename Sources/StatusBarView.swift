import AppKit

/// 底部状态栏：页码直跳输入框、翻页按钮、搜索结果前后导航、缩放控制
final class StatusBarView: NSView {

    var onPrevPage: (() -> Void)?
    var onNextPage: (() -> Void)?
    var onGotoPage: ((Int) -> Void)?
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onPrevSearch: (() -> Void)?
    var onNextSearch: (() -> Void)?

    private let prefixLabel = NSTextField(labelWithString: "第")
    let pageField = NSTextField(string: "1")
    private let totalLabel = NSTextField(labelWithString: "/ 0 页")
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private let searchLabel = NSTextField(labelWithString: "")

    private let separatorLine = NSView()
    private var prevSearchBtn: NSButton!
    private var nextSearchBtn: NSButton!
    private var zoomOutBtn: NSButton!
    private var zoomInBtn: NSButton!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        wantsLayer = true
        separatorLine.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        separatorLine.wantsLayer = true
        separatorLine.autoresizingMask = [.width, .minYMargin]
        addSubview(separatorLine)
        refreshAppearanceColors()

        prefixLabel.font = .systemFont(ofSize: 11)
        prefixLabel.frame = NSRect(x: 12, y: 5, width: 16, height: 18)
        addSubview(prefixLabel)

        pageField.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageField.alignment = .center
        pageField.frame = NSRect(x: 30, y: 4, width: 42, height: 20)
        pageField.target = self
        pageField.action = #selector(pageFieldSubmitted)
        addSubview(pageField)

        totalLabel.font = .systemFont(ofSize: 11)
        totalLabel.frame = NSRect(x: 76, y: 5, width: 64, height: 18)
        addSubview(totalLabel)

        addButton("chevron.left", x: 144, tooltip: "上一页", action: #selector(prevPage))
        addButton("chevron.right", x: 170, tooltip: "下一页", action: #selector(nextPage))

        searchLabel.font = .systemFont(ofSize: 11)
        searchLabel.textColor = .secondaryLabelColor
        searchLabel.alignment = .right
        addSubview(searchLabel)

        prevSearchBtn = addButton("chevron.up", x: 0, tooltip: "上一个搜索结果 (⇧⌘G)", action: #selector(prevSearch))
        nextSearchBtn = addButton("chevron.down", x: 0, tooltip: "下一个搜索结果 (⌘G)", action: #selector(nextSearch))
        prevSearchBtn.isHidden = true
        nextSearchBtn.isHidden = true

        zoomOutBtn = addButton("minus.magnifyingglass", x: 0, tooltip: "缩小 (⌘-)", action: #selector(zoomOut))
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        zoomLabel.alignment = .center
        addSubview(zoomLabel)
        zoomInBtn = addButton("plus.magnifyingglass", x: 0, tooltip: "放大 (⌘+)", action: #selector(zoomIn))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearanceColors()
    }

    private func refreshAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            self.separatorLine.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        zoomInBtn.frame = NSRect(x: w - 34, y: 3, width: 24, height: 22)
        zoomLabel.frame = NSRect(x: w - 84, y: 5, width: 48, height: 18)
        zoomOutBtn.frame = NSRect(x: w - 110, y: 3, width: 24, height: 22)

        nextSearchBtn.frame = NSRect(x: w - 148, y: 3, width: 22, height: 22)
        prevSearchBtn.frame = NSRect(x: w - 172, y: 3, width: 22, height: 22)
        searchLabel.frame = NSRect(x: w - 340, y: 5, width: 164, height: 18)
    }

    @discardableResult
    private func addButton(_ symbol: String, x: CGFloat, tooltip: String, action: Selector) -> NSButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
            ?? NSImage(systemSymbolName: "circle", accessibilityDescription: nil)!
        let b = NSButton(image: img, target: self, action: action)
        b.isBordered = false
        b.toolTip = tooltip
        b.frame = NSRect(x: x, y: 3, width: 24, height: 22)
        addSubview(b)
        return b
    }

    func update(page: Int, total: Int, scale: CGFloat, search: String) {
        if window?.firstResponder != pageField.currentEditor() {
            pageField.stringValue = total > 0 ? "\(page)" : "0"
        }
        totalLabel.stringValue = "/ \(total) 页"
        zoomLabel.stringValue = "\(Int((scale * 100).rounded()))%"
        searchLabel.stringValue = search
        let hasSearch = !search.isEmpty
        prevSearchBtn.isHidden = !hasSearch
        nextSearchBtn.isHidden = !hasSearch
    }

    @objc private func pageFieldSubmitted() {
        if let target = Int(pageField.stringValue.trimmingCharacters(in: .whitespaces)) {
            onGotoPage?(target)
        }
    }

    @objc private func prevPage() { onPrevPage?() }
    @objc private func nextPage() { onNextPage?() }
    @objc private func prevSearch() { onPrevSearch?() }
    @objc private func nextSearch() { onNextSearch?() }
    @objc private func zoomIn() { onZoomIn?() }
    @objc private func zoomOut() { onZoomOut?() }

    // MARK: - 自动化 UI Mock 交互模拟接口

    var displayedPageText: String { pageField.stringValue }
    var displayedZoomText: String { zoomLabel.stringValue }
    var displayedSearchText: String { searchLabel.stringValue }
    var isSearchNavVisible: Bool { !prevSearchBtn.isHidden && !nextSearchBtn.isHidden }

    func simulatePageJump(_ pageText: String) {
        pageField.stringValue = pageText
        pageFieldSubmitted()
    }
    func simulatePrevPage() { prevPage() }
    func simulateNextPage() { nextPage() }
    func simulatePrevSearch() { prevSearch() }
    func simulateNextSearch() { nextSearch() }
    func simulateZoomIn() { zoomIn() }
    func simulateZoomOut() { zoomOut() }
}
