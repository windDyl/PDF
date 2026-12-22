import AppKit
import PDFKit

/// 左侧栏：缩略图 / 书签大纲（支持增删与跳转）/ 标注列表（支持筛选、删除、导出）
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {

    var onGotoAnnotation: ((PDFPage, PDFAnnotation) -> Void)?
    var onDeleteAnnotation: ((PDFPage, PDFAnnotation) -> Void)?
    var onExportAnnotations: (() -> Void)?
    var onAddBookmark: (() -> Void)?

    private let segmented = NSSegmentedControl(
        labels: ["缩略图", "书签", "标注"], trackingMode: .selectOne,
        target: nil, action: #selector(tabChanged(_:))
    )
    private let thumbnailView = PDFThumbnailView()

    // 书签面板
    private let outlineContainer = NSView()
    private let outlineToolbar = NSView()
    private let outlineView = NSOutlineView()
    private let outlineScroll = NSScrollView()

    // 标注面板
    private let annotationContainer = NSView()
    private let annotToolbar = NSView()
    private let annotFilter = NSPopUpButton(frame: .zero, pullsDown: false)
    private let annotationScroll = NSScrollView()
    private let annotationStack = NSStackView()

    private weak var pdfView: PDFView?
    private var document: PDFDocument?
    private var annotationMap: [Int: (PDFPage, PDFAnnotation)] = [:]

    override func loadView() { view = NSView() }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width
        let h = view.bounds.height
        segmented.frame = NSRect(x: 8, y: h - 30, width: max(0, w - 16), height: 24)
        let body = NSRect(x: 0, y: 0, width: w, height: max(0, h - 36))
        thumbnailView.frame = body

        outlineContainer.frame = body
        outlineToolbar.frame = NSRect(x: 0, y: body.height - 28, width: w, height: 28)
        outlineScroll.frame = NSRect(x: 0, y: 0, width: w, height: max(0, body.height - 28))
        outlineView.frame = NSRect(x: 0, y: 0, width: w, height: max(0, body.height - 28))

        annotationContainer.frame = body
        annotToolbar.frame = NSRect(x: 0, y: body.height - 30, width: w, height: 30)
        annotFilter.frame = NSRect(x: 6, y: 4, width: max(80, w - 82), height: 22)
        annotationScroll.frame = NSRect(x: 0, y: 0, width: w, height: max(0, body.height - 30))
    }

    func configure(pdfView: PDFView, document: PDFDocument?) {
        self.pdfView = pdfView
        self.document = document
        thumbnailView.pdfView = pdfView
        outlineView.reloadData()
        rebuildAnnotations()
    }

    func reloadOutlines() {
        outlineView.reloadData()
    }

    private func setupUI() {
        view.wantsLayer = true
        segmented.target = self
        segmented.selectedSegment = 0
        segmented.font = .systemFont(ofSize: 11)
        view.addSubview(segmented)

        // 缩略图
        thumbnailView.thumbnailSize = NSSize(width: 120, height: 156)
        thumbnailView.maximumNumberOfColumns = 1
        thumbnailView.backgroundColor = .controlBackgroundColor
        view.addSubview(thumbnailView)

        // 书签大纲 + 增删按钮
        let addBm = NSButton(title: "+ 添加书签", target: self, action: #selector(addBookmarkTapped))
        addBm.bezelStyle = .rounded
        addBm.font = .systemFont(ofSize: 11)
        addBm.frame = NSRect(x: 6, y: 2, width: 96, height: 22)
        outlineToolbar.addSubview(addBm)

        let delBm = NSButton(title: "删除选中", target: self, action: #selector(deleteBookmarkTapped))
        delBm.bezelStyle = .rounded
        delBm.font = .systemFont(ofSize: 11)
        delBm.frame = NSRect(x: 108, y: 2, width: 78, height: 22)
        outlineToolbar.addSubview(delBm)

        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.headerView = nil
        outlineView.rowHeight = 24
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("outline"))
        col.width = 224
        outlineView.addTableColumn(col)
        outlineScroll.documentView = outlineView
        outlineScroll.hasVerticalScroller = true
        outlineContainer.addSubview(outlineToolbar)
        outlineContainer.addSubview(outlineScroll)
        view.addSubview(outlineContainer)

        // 标注列表 + 筛选 + 导出
        annotFilter.font = .systemFont(ofSize: 11)
        for item in ["全部标注", "高亮", "下划线", "删除线", "画笔", "直线/箭头", "图形", "便签", "文本框", "图章"] {
            annotFilter.addItem(withTitle: item)
        }
        annotFilter.target = self
        annotFilter.action = #selector(filterChanged)
        annotToolbar.addSubview(annotFilter)

        let exportBtn = NSButton(title: "导出", target: self, action: #selector(exportAnnotTapped))
        exportBtn.bezelStyle = .rounded
        exportBtn.font = .systemFont(ofSize: 11)
        exportBtn.frame = NSRect(x: Theme.sidebarWidth - 68, y: 4, width: 60, height: 22)
        exportBtn.autoresizingMask = [.minXMargin]
        annotToolbar.addSubview(exportBtn)

        annotationStack.orientation = .vertical
        annotationStack.alignment = .leading
        annotationStack.spacing = 6
        annotationStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        annotationScroll.documentView = annotationStack
        annotationScroll.hasVerticalScroller = true
        annotationContainer.addSubview(annotToolbar)
        annotationContainer.addSubview(annotationScroll)
        view.addSubview(annotationContainer)

        updateVisibility()
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        updateVisibility()
    }

    private func updateVisibility() {
        thumbnailView.isHidden = segmented.selectedSegment != 0
        outlineContainer.isHidden = segmented.selectedSegment != 1
        annotationContainer.isHidden = segmented.selectedSegment != 2
    }

    @objc private func addBookmarkTapped() {
        onAddBookmark?()
    }

    @objc private func deleteBookmarkTapped() {
        let row = outlineView.selectedRow
        guard row >= 0, let item = outlineView.item(atRow: row) as? PDFOutline else { return }
        NotificationCenter.default.post(name: .documentWillChange, object: nil, userInfo: ["label": "删除书签"])
        if DocumentOperations.shared.removeBookmark(item) {
            outlineView.reloadData()
        }
    }

    @objc private func filterChanged() {
        rebuildAnnotations()
    }

    @objc private func exportAnnotTapped() {
        onExportAnnotations?()
    }

    // MARK: - 标注列表

    func rebuildAnnotations() {
        annotationStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        annotationMap.removeAll()

        guard let doc = document else { return }
        let selectedFilter = annotFilter.titleOfSelectedItem ?? "全部标注"
        var index = 0

        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            for annot in page.annotations {
                if annot.type == "Widget" || annot.type == "Link" || annot.type == "Popup"
                    || DocumentOperations.isWatermarkAnnotation(annot) { continue }
                let typeLabel = DocumentOperations.shared.annotationDisplayName(annot.type)
                if !matchesFilter(type: annot.type, filter: selectedFilter) { continue }

                let rawContent = annot.contents == AnnotationManager.redactMarker
                    ? "待应用密文区域"
                    : (annot.contents ?? "").replacingOccurrences(of: "\n", with: " ")
                let snippet = rawContent.isEmpty ? "（无文字内容）" : String(rawContent.prefix(40))

                let row = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 46))
                row.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    row.widthAnchor.constraint(equalToConstant: 220),
                    row.heightAnchor.constraint(equalToConstant: 46)
                ])

                let gotoBtn = NSButton(title: "第 \(i + 1) 页 · \(typeLabel)\n\(snippet)",
                                       target: self, action: #selector(annotationTapped(_:)))
                gotoBtn.bezelStyle = .rounded
                gotoBtn.font = .systemFont(ofSize: 11)
                gotoBtn.alignment = .left
                gotoBtn.frame = NSRect(x: 0, y: 0, width: 192, height: 46)
                gotoBtn.tag = index
                row.addSubview(gotoBtn)

                let delBtn = NSButton(image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "删除")!,
                                      target: self, action: #selector(annotationDeleteTapped(_:)))
                delBtn.isBordered = false
                delBtn.frame = NSRect(x: 195, y: 12, width: 22, height: 22)
                delBtn.tag = index
                delBtn.toolTip = "删除此标注"
                row.addSubview(delBtn)

                annotationMap[index] = (page, annot)
                index += 1
                annotationStack.addArrangedSubview(row)
            }
        }
    }

    private func matchesFilter(type: String?, filter: String) -> Bool {
        if filter == "全部标注" { return true }
        switch filter {
        case "高亮": return type == "Highlight"
        case "下划线": return type == "Underline"
        case "删除线": return type == "StrikeOut"
        case "画笔": return type == "Ink"
        case "直线/箭头": return type == "Line"
        case "图形": return type == "Square" || type == "Circle"
        case "便签": return type == "Text"
        case "文本框": return type == "FreeText"
        case "图章": return type == "Stamp"
        default: return true
        }
    }

    @objc private func annotationTapped(_ sender: NSButton) {
        guard let entry = annotationMap[sender.tag] else { return }
        onGotoAnnotation?(entry.0, entry.1)
    }

    @objc private func annotationDeleteTapped(_ sender: NSButton) {
        guard let entry = annotationMap[sender.tag] else { return }
        onDeleteAnnotation?(entry.0, entry.1)
    }

    // MARK: - NSOutlineViewDataSource & NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return document?.outlineRoot?.numberOfChildren ?? 0 }
        return (item as? PDFOutline)?.numberOfChildren ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return document!.outlineRoot!.child(at: index)!
        }
        return (item as! PDFOutline).child(at: index)!
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        ((item as? PDFOutline)?.numberOfChildren ?? 0) > 0
    }

    func outlineView(_ outlineView: NSOutlineView,
                     viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let outline = item as? PDFOutline else { return nil }
        let cell = outlineView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("OutlineCell"), owner: self) as? NSTableCellView
            ?? {
                let v = NSTableCellView()
                v.identifier = NSUserInterfaceItemIdentifier("OutlineCell")
                let tf = NSTextField(labelWithString: "")
                tf.identifier = NSUserInterfaceItemIdentifier("title")
                tf.font = .systemFont(ofSize: 12)
                tf.lineBreakMode = .byTruncatingTail
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(tf)
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                v.textField = tf
                return v
            }()
        cell.textField?.stringValue = outline.label ?? "(无标题)"
        return cell
    }

    /// 修复原代码使用了不存在的 delegate 方法名导致点击书签无法跳转的 Bug
    func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outlineView.selectedRow
        guard row >= 0, let outline = outlineView.item(atRow: row) as? PDFOutline else { return }
        navigate(to: outline)
    }

    func navigate(to outline: PDFOutline) {
        if let dest = outline.destination {
            pdfView?.go(to: dest)
        } else if let action = outline.action {
            pdfView?.perform(action)
        }
    }

    // MARK: - 自动化 UI Mock 交互模拟接口

    var displayedAnnotationCount: Int { annotationMap.count }
    var outlineRowCount: Int { outlineView.numberOfRows }

    func selectTab(_ index: Int) {
        segmented.selectedSegment = index
        updateVisibility()
    }

    func selectAnnotationFilter(_ title: String) {
        annotFilter.selectItem(withTitle: title)
        rebuildAnnotations()
    }

    func simulateTapFirstAnnotation() {
        guard let entry = annotationMap[0] else { return }
        onGotoAnnotation?(entry.0, entry.1)
    }

    func simulateDeleteFirstAnnotation() {
        guard let entry = annotationMap[0] else { return }
        onDeleteAnnotation?(entry.0, entry.1)
    }

    func simulateExportAnnotations() { onExportAnnotations?() }
    func simulateAddBookmark() { onAddBookmark?() }
}
