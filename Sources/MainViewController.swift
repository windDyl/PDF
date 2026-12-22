import AppKit
import PDFKit
import UniformTypeIdentifiers

/// 主控制器：整合阅读、标注、文本编辑、密文、水印、OCR、页面管理、加密、搜索与撤销重做
final class MainViewController: NSViewController {

    let toolbar = ToolbarView(frame: .zero)
    let sidebar = SidebarViewController()
    let pdfView = AnnotatablePDFView(frame: .zero)
    let statusBar = StatusBarView(frame: .zero)
    let history = HistoryManager(maxCapacity: 100)

    private(set) var document: PDFDocument?
    private(set) var currentURL: URL?
    private(set) var searchResults: [PDFSelection] = []
    private(set) var searchIndex = 0
    private var sidebarVisible = true
    private(set) var readingTheme: ReadingTheme = .light

    /// 记忆用户最近选择的图章样式，便于连续盖章
    private var lastStampText: String = StampPreset.approved.rawValue
    private var lastStampColor: NSColor = StampPreset.approved.color
    private var notificationTokens: [NSObjectProtocol] = []

    deinit {
        NotificationCenter.default.removeObserver(self)
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupBindings()
        updateStatus()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width
        let h = view.bounds.height
        toolbar.frame = NSRect(x: 0, y: h - Theme.toolbarHeight, width: w, height: Theme.toolbarHeight)
        statusBar.frame = NSRect(x: 0, y: 0, width: w, height: Theme.statusHeight)
        let bodyY = Theme.statusHeight
        let bodyH = max(0, h - Theme.toolbarHeight - Theme.statusHeight)
        let sw = sidebarVisible ? Theme.sidebarWidth : 0
        sidebar.view.frame = NSRect(x: 0, y: bodyY, width: sw, height: bodyH)
        sidebar.view.isHidden = !sidebarVisible
        pdfView.frame = NSRect(x: sw, y: bodyY, width: max(0, w - sw), height: bodyH)
    }

    private func setupUI() {
        view.addSubview(pdfView)
        view.addSubview(sidebar.view)
        view.addSubview(toolbar)
        view.addSubview(statusBar)

        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = Theme.canvasBG
    }

    // MARK: - 事件绑定

    private func setupBindings() {
        history.onChange = { [weak self] canUndo, canRedo in
            self?.toolbar.historyDidChange(
                canUndo: canUndo,
                canRedo: canRedo,
                undoLabel: self?.history.lastUndoLabel,
                redoLabel: self?.history.lastRedoLabel
            )
        }

        toolbar.onTool = { [weak self] tool in
            guard let self else { return }
            self.pdfView.currentTool = tool
            self.toolbar.activeTool = tool
            // 若用户先拖选了文本再点击「编辑文本」/「高亮」等工具，立即对已有选区生效
            if tool.usesTextSelection && tool != .select {
                self.pdfView.triggerSelectionToolIfNeeded()
            }
        }

        toolbar.onAction = { [weak self] action in
            self?.handleAction(action)
        }

        toolbar.onColor = { [weak self] color in
            guard let self else { return }
            self.pdfView.strokeColor = color
            self.pdfView.inkColor = color
            AnnotationManager.shared.strokeColor = color
            AnnotationManager.shared.inkColor = color
        }

        toolbar.onLineWidth = { [weak self] width in
            self?.pdfView.lineWidth = width
            AnnotationManager.shared.lineWidth = width
        }

        toolbar.onSearch = { [weak self] query in
            self?.performSearch(query)
        }

        sidebar.onGotoAnnotation = { [weak self] page, annot in
            guard let self else { return }
            self.pdfView.go(to: annot.bounds, on: page)
            self.pdfView.setNeedsDisplay(self.pdfView.bounds)
        }

        sidebar.onDeleteAnnotation = { [weak self] page, annot in
            AnnotationManager.shared.remove(annot, from: page)
            self?.pdfView.setNeedsDisplay(self?.pdfView.bounds ?? .zero)
        }

        sidebar.onExportAnnotations = { [weak self] in
            self?.exportAnnotationsSummary()
        }

        sidebar.onAddBookmark = { [weak self] in
            self?.promptAddBookmark()
        }

        statusBar.onPrevPage = { [weak self] in self?.pdfView.goToPreviousPage(nil) }
        statusBar.onNextPage = { [weak self] in self?.pdfView.goToNextPage(nil) }
        statusBar.onGotoPage = { [weak self] pageNum in self?.gotoPage(pageNum) }
        statusBar.onZoomIn = { [weak self] in self?.zoom(by: 1.2) }
        statusBar.onZoomOut = { [weak self] in self?.zoom(by: 1 / 1.2) }
        statusBar.onPrevSearch = { [weak self] in self?.navigateSearch(forward: false) }
        statusBar.onNextSearch = { [weak self] in self?.navigateSearch(forward: true) }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(pageChanged),
                       name: Notification.Name("PDFViewPageChangedNotification"), object: pdfView)
        nc.addObserver(self, selector: #selector(pageChanged),
                       name: Notification.Name("PDFViewScaleChangedNotification"), object: pdfView)
        notificationTokens.append(nc.addObserver(forName: .toolChanged, object: nil, queue: .main) { [weak self] note in
            if let tool = note.object as? AnnotTool {
                self?.toolbar.activeTool = tool
            }
        })
        notificationTokens.append(nc.addObserver(forName: .annotationDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.sidebar.rebuildAnnotations()
            self?.updateStatus()
        })
        notificationTokens.append(nc.addObserver(forName: .documentWillChange, object: nil, queue: .main) { [weak self] note in
            let label = note.userInfo?["label"] as? String ?? "操作"
            self?.pushHistory(label: label)
        })
        notificationTokens.append(nc.addObserver(forName: .documentDidReplace, object: nil, queue: .main) { [weak self] note in
            guard let newDoc = note.object as? PDFDocument, let self else { return }
            self.replaceDocumentKeepingPage(newDoc)
        })
        notificationTokens.append(nc.addObserver(forName: .editTextRequested, object: nil, queue: .main) { [weak self] note in
            guard let selection = note.object as? PDFSelection else { return }
            self?.editSelectedText(selection)
        })
        notificationTokens.append(nc.addObserver(forName: .editAnnotationRequested, object: nil, queue: .main) { [weak self] note in
            guard let annot = note.object as? PDFAnnotation,
                  let page = note.userInfo?["page"] as? PDFPage else { return }
            self?.editExistingAnnotation(annot, on: page)
        })
        notificationTokens.append(nc.addObserver(forName: .addFreeTextRequested, object: nil, queue: .main) { [weak self] note in
            guard let page = note.userInfo?["page"] as? PDFPage,
                  let point = note.userInfo?["point"] as? CGPoint else { return }
            self?.addFreeText(at: point, on: page)
        })
        notificationTokens.append(nc.addObserver(forName: .addNoteRequested, object: nil, queue: .main) { [weak self] note in
            guard let page = note.userInfo?["page"] as? PDFPage,
                  let point = note.userInfo?["point"] as? CGPoint else { return }
            self?.addNoteWithPrompt(at: point, on: page)
        })
        notificationTokens.append(nc.addObserver(forName: .addStampRequested, object: nil, queue: .main) { [weak self] note in
            guard let page = note.userInfo?["page"] as? PDFPage,
                  let point = note.userInfo?["point"] as? CGPoint else { return }
            self?.addStampWithPrompt(at: point, on: page)
        })
        notificationTokens.append(nc.addObserver(forName: .addSignatureRequested, object: nil, queue: .main) { [weak self] note in
            guard let page = note.userInfo?["page"] as? PDFPage,
                  let point = note.userInfo?["point"] as? CGPoint else { return }
            self?.addSignatureWithPrompt(at: point, on: page)
        })
        notificationTokens.append(nc.addObserver(forName: .pageActionRequested, object: nil, queue: .main) { [weak self] note in
            guard let cmd = note.object as? String else { return }
            switch cmd {
            case "ocrCurrentPage": self?.runOCR(currentPageOnly: true)
            case "rotateRight": self?.rotate(90)
            case "insertBlankAfter": self?.insertBlankPageAfterCurrent()
            default: break
            }
        })
    }

    // MARK: - 文本编辑与标注弹窗

    private func editSelectedText(_ selection: PDFSelection) {
        let raw = (selection.string ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lineSegs = selection.selectionsByLine()
        let original: String
        if lineSegs.count > 1 && !raw.contains("\n") {
            original = lineSegs
                .compactMap { $0.string?.trimmingCharacters(in: .newlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        } else {
            original = raw
        }
        guard !original.isEmpty else { return }
        let detected = AnnotationManager.shared.detectedTextStyle(for: selection)
        let detectedSize = detected.font.pointSize > 0 ? detected.font.pointSize : AnnotationManager.shared.fontSize
        let panel = TextEditPanel(
            title: "编辑选中文本",
            text: original,
            fontSize: detectedSize,
            color: detected.color
        )
        panel.onConfirm = { [weak self] newText, size, color in
            _ = self?.applyTextEdit(
                selection: selection,
                original: original,
                detectedSize: detectedSize,
                detectedColor: detected.color,
                newText: newText,
                newSize: size,
                newColor: color
            )
        }
        panel.presentModally()
        pdfView.currentSelection = nil
    }

    /// 执行选中文本替换（支持仅改文字、仅改字号、仅改颜色或组合修改），可供自动化 Mock 测试直接调用
    @discardableResult
    func applyTextEdit(selection: PDFSelection,
                       original: String,
                       detectedSize: CGFloat,
                       detectedColor: NSColor,
                       newText: String,
                       newSize: CGFloat,
                       newColor: NSColor) -> Bool {
        guard !newText.isEmpty, let doc = document else { return false }
        let textChanged = newText != original
        let sizeChanged = abs(newSize - detectedSize) > 0.1
        let colorChanged = !Self.colorsApproximatelyEqual(newColor, detectedColor)
        guard textChanged || sizeChanged || colorChanged else { return false }

        let count = AnnotationManager.shared.replaceSelectedText(
            in: doc, selection: selection, with: newText, fontSize: newSize, textColor: newColor
        )
        if count > 0 {
            AnnotationManager.shared.fontSize = newSize
            AnnotationManager.shared.textColor = newColor
            return true
        }
        return false
    }

    private static func colorsApproximatelyEqual(_ a: NSColor, _ b: NSColor, eps: CGFloat = 0.01) -> Bool {
        guard let ca = a.usingColorSpace(.sRGB), let cb = b.usingColorSpace(.sRGB) else {
            return a == b
        }
        return abs(ca.redComponent - cb.redComponent) < eps
            && abs(ca.greenComponent - cb.greenComponent) < eps
            && abs(ca.blueComponent - cb.blueComponent) < eps
            && abs(ca.alphaComponent - cb.alphaComponent) < eps
    }

    private func editExistingAnnotation(_ annot: PDFAnnotation, on page: PDFPage) {
        let currentSize = annot.font?.pointSize ?? AnnotationManager.shared.fontSize
        let currentColor = annot.type == "Text" ? annot.color : (annot.fontColor ?? .black)
        let panel = TextEditPanel(
            title: annot.type == "Text" ? "编辑便签" : "编辑文本框",
            text: annot.contents ?? "",
            fontSize: currentSize,
            color: currentColor
        )
        panel.onConfirm = { [weak self] text, size, color in
            self?.applyAnnotationEdit(annot, on: page, text: text, fontSize: size, color: color)
        }
        panel.presentModally()
    }

    /// 更新已有文本框/便签的内容、字号与颜色，自动按新字号扩容文本框边界避免文字裁切
    func applyAnnotationEdit(_ annot: PDFAnnotation, on page: PDFPage, text: String, fontSize: CGFloat, color: NSColor) {
        pushHistory(label: "编辑标注")
        annot.contents = text
        if annot.type == "Text" {
            annot.color = color
        } else if annot.type == "FreeText" {
            annot.font = NSFont.systemFont(ofSize: fontSize)
            annot.fontColor = color
            let lines = max(1, text.components(separatedBy: .newlines).count)
            let neededH = CGFloat(lines) * (fontSize + 8) + 12
            let neededW = max(annot.bounds.width, min(420, CGFloat(text.count) * fontSize * 0.75 + 24))
            if neededH > annot.bounds.height || neededW > annot.bounds.width {
                let topY = annot.bounds.maxY
                annot.bounds = CGRect(
                    x: annot.bounds.minX,
                    y: topY - max(annot.bounds.height, neededH),
                    width: neededW,
                    height: max(annot.bounds.height, neededH)
                )
            }
        }
        page.removeAnnotation(annot)
        page.addAnnotation(annot)
        sidebar.rebuildAnnotations()
        pdfView.setNeedsDisplay(pdfView.bounds)
    }

    private func addFreeText(at point: CGPoint, on page: PDFPage) {
        let panel = TextEditPanel(title: "添加文本框", text: "", fontSize: AnnotationManager.shared.fontSize, color: .black)
        panel.onConfirm = { [weak self] text, size, color in
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            let lines = max(1, clean.components(separatedBy: .newlines).count)
            let rect = CGRect(x: point.x, y: point.y - CGFloat(lines) * (size + 6),
                              width: max(180, min(360, CGFloat(clean.count) * size * 0.8 + 24)),
                              height: CGFloat(lines) * (size + 8) + 12)
            _ = AnnotationManager.shared.addFreeText(page: page, rect: rect, text: clean, color: color, size: size)
            AnnotationManager.shared.fontSize = size
            self?.pdfView.setNeedsDisplay(self?.pdfView.bounds ?? .zero)
        }
        panel.presentModally()
    }

    private func addNoteWithPrompt(at point: CGPoint, on page: PDFPage) {
        let panel = TextEditPanel(title: "添加便签备注", text: "", fontSize: 13, color: .black)
        panel.onConfirm = { [weak self] text, _, _ in
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = AnnotationManager.shared.addNote(
                page: page, at: point,
                color: self?.pdfView.strokeColor ?? .systemYellow,
                text: clean.isEmpty ? "备注" : clean
            )
            self?.pdfView.setNeedsDisplay(self?.pdfView.bounds ?? .zero)
        }
        panel.presentModally()
    }

    private func addStampWithPrompt(at point: CGPoint, on page: PDFPage) {
        let panel = StampPickerPanel()
        panel.onSelect = { [weak self] text, color in
            self?.lastStampText = text
            self?.lastStampColor = color
            _ = AnnotationManager.shared.addStamp(page: page, at: point, text: text, color: color)
            self?.pdfView.setNeedsDisplay(self?.pdfView.bounds ?? .zero)
        }
        panel.presentModally()
    }

    private func addSignatureWithPrompt(at point: CGPoint, on page: PDFPage) {
        let panel = SignaturePanel()
        panel.onConfirm = { [weak self] img in
            let w: CGFloat = 170
            let h: CGFloat = 72
            let rect = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
            _ = AnnotationManager.shared.addImageAnnotation(page: page, rect: rect, image: img, label: "手写签名")
            self?.pdfView.setNeedsDisplay(self?.pdfView.bounds ?? .zero)
        }
        panel.presentModally()
    }

    // MARK: - 工具栏与菜单动作

    func handleActionFromMenu(_ action: ToolbarAction) {
        handleAction(action)
    }

    func focusSearchField() {
        toolbar.focusSearch()
    }

    private func handleAction(_ action: ToolbarAction) {
        switch action {
        case .open: openFilePanel()
        case .save: saveDocument(saveAs: false)
        case .saveAs: saveDocument(saveAs: true)
        case .print: printDocument()
        case .zoomIn: zoom(by: 1.2)
        case .zoomOut: zoom(by: 1 / 1.2)
        case .fitWidth: fitWidth()
        case .fitPage: fitPage()
        case .actualSize:
            pdfView.autoScales = false
            pdfView.scaleFactor = 1.0
        case .prevPage: pdfView.goToPreviousPage(nil)
        case .nextPage: pdfView.goToNextPage(nil)
        case .rotateLeft: rotate(-90)
        case .rotateRight: rotate(90)
        case .toggleSidebar:
            sidebarVisible.toggle()
            view.needsLayout = true
        case .toggleDarkMode:
            applyReadingTheme(readingTheme == .dark ? .light : .dark)
        case .cycleTheme:
            applyReadingTheme(readingTheme.next)
        case .clearPage:
            if let page = pdfView.currentPage { AnnotationManager.shared.clearAnnotations(on: page) }
        case .undoLast: undoLast()
        case .redoLast: redoLast()
        case .continuousMode: pdfView.displayMode = .singlePageContinuous
        case .singlePageMode: pdfView.displayMode = .singlePage
        case .twoUpMode: pdfView.displayMode = .twoUp
        case .twoUpContinuousMode: pdfView.displayMode = .twoUpContinuous
        case .insertImage: insertImageIntoCurrentPage()
        case .applyRedactions: applyAllRedactions()
        case .watermark: showWatermarkPanel()
        case .removeWatermark: removeAllWatermarks()
        case .headerFooter: showHeaderFooterPanel()
        case .ocrPage: runOCR(currentPageOnly: true)
        case .insertBlankPage: insertBlankPageAfterCurrent()
        case .duplicatePage: duplicateCurrentPage()
        case .deletePage: deleteCurrentPage()
        case .extractPages: extractPagesPrompt()
        case .mergePDF: mergeExternalPDFs()
        case .splitPDF: splitDocumentPrompt()
        case .exportImages: exportImagesPrompt()
        case .exportText: exportPlainText()
        case .encryptPDF: showEncryptPanel()
        case .documentInfo: showDocumentInfoPanel()
        }
        updateStatus()
    }

    // MARK: - 阅读主题

    func applyReadingTheme(_ theme: ReadingTheme) {
        readingTheme = theme
        NSApp.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        pdfView.backgroundColor = theme.canvasColor
    }

    // MARK: - 文档打开 / 加载 / 保存

    /// 直接加载内存中的 PDFDocument（供常规打开和自动化测试共用）
    func loadDocument(_ doc: PDFDocument, url: URL? = nil) {
        document = doc
        currentURL = url
        pdfView.document = doc
        pdfView.autoScales = true
        pdfView.highlightedSelections = nil
        searchResults.removeAll()
        searchIndex = 0
        sidebar.configure(pdfView: pdfView, document: doc)
        history.clear()
        if let url {
            RecentFiles.add(url)
            view.window?.title = url.lastPathComponent
        }
        updateStatus()
    }

    func openDocument(url: URL) {
        guard let doc = PDFDocument(url: url) else {
            showInfoAlert(title: "无法打开文档", message: "文件可能已损坏或不是有效的 PDF：\(url.lastPathComponent)")
            return
        }
        if doc.isLocked {
            let alert = NSAlert()
            alert.messageText = "文档已加密"
            alert.informativeText = "请输入打开密码以解锁「\(url.lastPathComponent)」："
            let passField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
            alert.accessoryView = passField
            alert.addButton(withTitle: "解锁")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                if !doc.unlock(withPassword: passField.stringValue) {
                    showInfoAlert(title: "密码错误", message: "无法解锁此加密 PDF 文档。")
                    return
                }
            } else {
                return
            }
        }
        loadDocument(doc, url: url)
    }

    func openFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.pdf]
        if let window = view.window, window.isVisible {
            panel.beginSheetModal(for: window) { [weak self] response in
                if response == .OK, let url = panel.url { self?.openDocument(url: url) }
            }
        } else {
            view.window?.makeKeyAndOrderFront(nil)
            panel.begin { [weak self] response in
                if response == .OK, let url = panel.url { self?.openDocument(url: url) }
            }
        }
    }

    func saveDocument(saveAs: Bool) {
        guard let doc = document else { return }
        if !saveAs, let url = currentURL {
            let ok = AnnotationManager.shared.exportReadyDocument(doc).write(to: url)
            if !ok { showSaveError() }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.pdf]
        panel.nameFieldStringValue = currentURL?.lastPathComponent ?? "未命名.pdf"
        let commitSave: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            if AnnotationManager.shared.exportReadyDocument(doc).write(to: url) {
                self?.currentURL = url
                self?.view.window?.title = url.lastPathComponent
            } else {
                self?.showSaveError()
            }
        }
        if let win = view.window {
            panel.beginSheetModal(for: win, completionHandler: commitSave)
        } else {
            commitSave(panel.runModal())
        }
    }

    private func showSaveError() {
        showInfoAlert(title: "保存失败", message: "无法写入 PDF 文件，请检查文件权限。")
    }

    func printDocument() {
        guard let doc = document else { return }
        let printView = PDFView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        printView.document = doc
        let info = NSPrintInfo.shared
        let op = NSPrintOperation(view: printView, printInfo: info)
        if let win = view.window {
            op.runModal(for: win, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    // MARK: - 主流编辑与页面工具

    private func currentPageIndex() -> Int {
        guard let doc = document, let page = pdfView.currentPage else { return 0 }
        return doc.index(for: page)
    }

    private func replaceDocumentKeepingPage(_ newDoc: PDFDocument, targetPageIndex: Int? = nil) {
        let keepIndex = targetPageIndex ?? currentPageIndex()
        pdfView.clearSelectedAnnotation()
        document = newDoc
        pdfView.document = newDoc
        sidebar.configure(pdfView: pdfView, document: newDoc)
        let clamped = max(0, min(keepIndex, max(0, newDoc.pageCount - 1)))
        if let targetPage = newDoc.page(at: clamped) {
            pdfView.go(to: targetPage)
        }
        // 文档替换（编辑文本 / 撤回 / 下一步 / 页眉页脚）后刷新搜索高亮，避免残留旧文档的失效 PDFSelection
        let activeQuery = toolbar.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if activeQuery.isEmpty {
            searchResults.removeAll()
            searchIndex = 0
            pdfView.highlightedSelections = nil
        } else {
            searchResults = newDoc.findString(activeQuery, withOptions: [.caseInsensitive])
            searchIndex = searchResults.isEmpty ? 0 : min(searchIndex, searchResults.count - 1)
            for sel in searchResults { sel.color = NSColor.systemYellow.withAlphaComponent(0.45) }
            pdfView.highlightedSelections = searchResults.isEmpty ? nil : searchResults
        }
        updateStatus()
    }

    private func insertImageIntoCurrentPage() {
        guard let page = pdfView.currentPage else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.png, UTType.jpeg, UTType.tiff, UTType.heic]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) else { return }
        let pageBounds = page.bounds(for: .mediaBox)
        let maxW = pageBounds.width * 0.45
        let ratio = img.size.height / max(1, img.size.width)
        let w = min(maxW, img.size.width)
        let h = w * ratio
        let rect = CGRect(x: pageBounds.midX - w / 2, y: pageBounds.midY - h / 2, width: w, height: h)
        _ = AnnotationManager.shared.addImageAnnotation(page: page, rect: rect, image: img, label: url.lastPathComponent)
        pdfView.setNeedsDisplay(pdfView.bounds)
    }

    private func applyAllRedactions() {
        guard let doc = document else { return }
        let result = AnnotationManager.shared.applyRedactions(in: doc)
        if result.appliedCount == 0 {
            showInfoAlert(title: "暂无待应用密文", message: "请先使用「编辑 → 涂黑」工具框选需要永久遮盖的区域。")
        } else {
            showInfoAlert(title: "密文涂黑已生效", message: "已永久遮盖 \(result.appliedCount) 处敏感区域，底层文字已清除。")
        }
    }

    private func showWatermarkPanel() {
        guard let doc = document else { return }
        let panel = WatermarkPanel(totalPages: doc.pageCount)
        panel.onConfirm = { [weak self] config in
            guard let self, let doc = self.document else { return }
            self.pushHistory(label: "添加水印")
            if DocumentOperations.shared.addWatermark(to: doc, config: config) != nil {
                self.pdfView.setNeedsDisplay(self.pdfView.bounds)
                self.updateStatus()
            }
        }
        panel.presentModally()
    }

    private func removeAllWatermarks() {
        guard let doc = document else { return }
        let hasAny = (0..<doc.pageCount).contains { idx in
            doc.page(at: idx)?.annotations.contains { DocumentOperations.isWatermarkAnnotation($0) } == true
        }
        guard hasAny else {
            showInfoAlert(title: "未检测到可移除水印", message: "当前文档中没有找到水印标注。")
            return
        }
        pushHistory(label: "移除水印")
        let count = DocumentOperations.shared.removeWatermarks(from: doc)
        pdfView.setNeedsDisplay(pdfView.bounds)
        showInfoAlert(title: "已移除水印", message: "已从文档中移除 \(count) 处水印（可通过 ⌘Z 撤销）。")
    }

    private func showHeaderFooterPanel() {
        guard document != nil else { return }
        let panel = HeaderFooterPanel()
        panel.onConfirm = { [weak self] config in
            guard let self, let doc = self.document else { return }
            self.pushHistory(label: "页眉页脚")
            if let updated = DocumentOperations.shared.addHeaderFooter(to: doc, config: config) {
                self.replaceDocumentKeepingPage(updated)
            }
        }
        panel.presentModally()
    }

    func runOCR(currentPageOnly: Bool) {
        guard let doc = document else { return }
        let idx = currentPageIndex()
        let indices = currentPageOnly ? [idx] : Array(0..<doc.pageCount)
        OCRService.shared.recognizeDocument(doc, pageIndices: indices) { [weak self] result in
            switch result {
            case .success(let pages):
                let combined = pages.map { "=== 第 \($0.pageIndex + 1) 页 ===\n\($0.text)" }.joined(separator: "\n\n")
                let title = currentPageOnly ? "OCR 识别结果（第 \(idx + 1) 页）" : "OCR 全文识别结果"
                OCRResultPanel(title: title, text: combined).presentModally()
            case .failure(let err):
                self?.showInfoAlert(title: "OCR 识别失败", message: err.localizedDescription)
            }
        }
    }

    private func insertBlankPageAfterCurrent() {
        guard let doc = document else { return }
        let idx = currentPageIndex()
        pushHistory(label: "插入空白页")
        if DocumentOperations.shared.insertBlankPage(in: doc, at: idx + 1) {
            refreshDocumentUI(goToIndex: idx + 1)
        }
    }

    private func duplicateCurrentPage() {
        guard let doc = document else { return }
        let idx = currentPageIndex()
        pushHistory(label: "复制页面")
        if DocumentOperations.shared.duplicatePage(in: doc, at: idx) {
            refreshDocumentUI(goToIndex: idx + 1)
        }
    }

    private func deleteCurrentPage() {
        guard let doc = document else { return }
        guard doc.pageCount > 1 else {
            showInfoAlert(title: "无法删除", message: "文档至少需要保留 1 页。")
            return
        }
        let idx = currentPageIndex()
        pushHistory(label: "删除页面")
        if DocumentOperations.shared.deletePage(in: doc, at: idx) {
            refreshDocumentUI(goToIndex: min(idx, doc.pageCount - 1))
        }
    }

    private func extractPagesPrompt() {
        guard let doc = document else { return }
        guard let rangeStr = promptInput(title: "提取页面",
                                         message: "输入要提取的页码范围（总计 \(doc.pageCount) 页，例：1-3, 5）：",
                                         defaultValue: "\(currentPageIndex() + 1)") else { return }
        let indices = DocumentOperations.shared.parsePageRange(rangeStr, pageCount: doc.pageCount)
        guard let extracted = DocumentOperations.shared.extractPages(from: doc, indices: indices) else {
            showInfoAlert(title: "页码范围无效", message: "请输入 1 到 \(doc.pageCount) 之间的有效页码。")
            return
        }
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [UTType.pdf]
        savePanel.nameFieldStringValue = "提取页面.pdf"
        if savePanel.runModal() == .OK, let url = savePanel.url {
            if extracted.write(to: url) {
                showInfoAlert(title: "提取成功", message: "已提取 \(extracted.pageCount) 页到 \(url.lastPathComponent)。")
            }
        }
    }

    private func mergeExternalPDFs() {
        guard let doc = document else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.pdf]
        panel.allowsMultipleSelection = true
        panel.message = "选择一个或多个要追加合并的 PDF 文件"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let extraDocs = panel.urls.compactMap { PDFDocument(url: $0) }
        guard !extraDocs.isEmpty else { return }
        pushHistory(label: "合并 PDF")
        if let merged = DocumentOperations.shared.mergeDocuments([doc] + extraDocs) {
            replaceDocumentKeepingPage(merged)
        }
    }

    private func splitDocumentPrompt() {
        guard let doc = document else { return }
        guard let str = promptInput(title: "拆分 PDF",
                                    message: "每个拆分文件包含多少页？（当前共 \(doc.pageCount) 页）",
                                    defaultValue: "1"),
              let chunkSize = Int(str.trimmingCharacters(in: .whitespaces)), chunkSize > 0 else { return }
        let chunks = DocumentOperations.shared.splitDocument(doc, pagesPerChunk: chunkSize)
        guard !chunks.isEmpty else { return }

        let dirPanel = NSOpenPanel()
        dirPanel.canChooseFiles = false
        dirPanel.canChooseDirectories = true
        dirPanel.canCreateDirectories = true
        dirPanel.message = "选择拆分后 PDF 的输出目录"
        guard dirPanel.runModal() == .OK, let dir = dirPanel.url else { return }

        let base = currentURL?.deletingPathExtension().lastPathComponent ?? "split"
        var saved = 0
        for (i, sub) in chunks.enumerated() {
            let outURL = dir.appendingPathComponent("\(base)_part\(i + 1).pdf")
            if sub.write(to: outURL) { saved += 1 }
        }
        showInfoAlert(title: "拆分完成", message: "已成功生成 \(saved) 个 PDF 文件。")
    }

    private func exportImagesPrompt() {
        guard let doc = document else { return }
        let dirPanel = NSOpenPanel()
        dirPanel.canChooseFiles = false
        dirPanel.canChooseDirectories = true
        dirPanel.canCreateDirectories = true
        dirPanel.message = "选择导出 PNG 图片的目标目录"
        guard dirPanel.runModal() == .OK, let dir = dirPanel.url else { return }

        let base = currentURL?.deletingPathExtension().lastPathComponent ?? "page"
        do {
            let files = try DocumentOperations.shared.exportImages(
                from: doc, format: .png, dpi: 144, baseName: base, toDirectory: dir
            )
            showInfoAlert(title: "导出图片完成", message: "已导出 \(files.count) 张高清 PNG 图片到目标目录。")
        } catch {
            showInfoAlert(title: "导出失败", message: error.localizedDescription)
        }
    }

    private func exportPlainText() {
        guard let doc = document else { return }
        let text = DocumentOperations.shared.exportPlainText(from: doc)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.plainText]
        let base = currentURL?.deletingPathExtension().lastPathComponent ?? "文档"
        panel.nameFieldStringValue = "\(base).txt"
        if panel.runModal() == .OK, let url = panel.url {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func exportAnnotationsSummary() {
        guard let doc = document else { return }
        let title = currentURL?.deletingPathExtension().lastPathComponent ?? "PDF 文档"
        let md = DocumentOperations.shared.exportAnnotationsSummary(from: doc, documentTitle: title)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.plainText]
        panel.nameFieldStringValue = "\(title)_标注摘要.md"
        if panel.runModal() == .OK, let url = panel.url {
            try? md.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func showEncryptPanel() {
        guard let doc = document else { return }
        let panel = EncryptPanel()
        panel.onConfirm = { [weak self] userPass, ownerPass in
            let savePanel = NSSavePanel()
            savePanel.allowedContentTypes = [UTType.pdf]
            let base = self?.currentURL?.deletingPathExtension().lastPathComponent ?? "文档"
            savePanel.nameFieldStringValue = "\(base)_已加密.pdf"
            if savePanel.runModal() == .OK, let url = savePanel.url {
                let ready = AnnotationManager.shared.exportReadyDocument(doc)
                if DocumentOperations.shared.encryptAndWrite(
                    document: ready, to: url, userPassword: userPass, ownerPassword: ownerPass
                ) {
                    self?.showInfoAlert(title: "加密保存成功", message: "已生成密码保护的 PDF：\(url.lastPathComponent)")
                } else {
                    self?.showSaveError()
                }
            }
        }
        panel.presentModally()
    }

    private func showDocumentInfoPanel() {
        guard let doc = document else { return }
        let info = DocumentOperations.shared.documentInfo(of: doc, url: currentURL)
        let panel = DocumentInfoPanel(info: info)
        panel.onSave = { [weak self] title, author, subject, keywords in
            guard let doc = self?.document else { return }
            self?.pushHistory(label: "修改文档属性")
            DocumentOperations.shared.updateMetadata(
                of: doc, title: title, author: author, subject: subject, keywords: keywords
            )
        }
        panel.presentModally()
    }

    private func promptAddBookmark() {
        guard let doc = document else { return }
        let idx = currentPageIndex()
        guard let title = promptInput(title: "添加书签",
                                      message: "为第 \(idx + 1) 页设置书签标题：",
                                      defaultValue: "第 \(idx + 1) 页") else { return }
        pushHistory(label: "添加书签")
        _ = DocumentOperations.shared.addBookmark(to: doc, title: title, pageIndex: idx)
        sidebar.reloadOutlines()
    }

    private func refreshDocumentUI(goToIndex: Int) {
        guard let doc = document else { return }
        pdfView.document = nil
        pdfView.document = doc
        sidebar.configure(pdfView: pdfView, document: doc)
        let clamped = max(0, min(goToIndex, max(0, doc.pageCount - 1)))
        if let page = doc.page(at: clamped) { pdfView.go(to: page) }
        updateStatus()
    }

    // MARK: - 视图与页面跳转

    func gotoPage(_ oneBasedPage: Int) {
        guard let doc = document, doc.pageCount > 0 else { return }
        let clamped = max(1, min(oneBasedPage, doc.pageCount))
        if let page = doc.page(at: clamped - 1) {
            pdfView.go(to: page)
            updateStatus()
        }
    }

    private func zoom(by factor: CGFloat) {
        pdfView.autoScales = false
        pdfView.scaleFactor = max(0.25, min(6.0, pdfView.scaleFactor * factor))
        updateStatus()
    }

    private func effectiveDisplaySize(for page: PDFPage) -> CGSize {
        let b = page.bounds(for: .mediaBox)
        return (page.rotation % 180 != 0) ? CGSize(width: b.height, height: b.width) : b.size
    }

    private func fitWidth() {
        guard let page = pdfView.currentPage else { return }
        let size = effectiveDisplaySize(for: page)
        guard size.width > 0 else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = pdfView.bounds.width / size.width
        updateStatus()
    }

    private func fitPage() {
        guard let page = pdfView.currentPage else { return }
        let size = effectiveDisplaySize(for: page)
        guard size.width > 0, size.height > 0 else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = min(pdfView.bounds.width / size.width, pdfView.bounds.height / size.height)
        updateStatus()
    }

    private func rotate(_ delta: Int) {
        guard let doc = document, let page = pdfView.currentPage else { return }
        let idx = doc.index(for: page)
        pushHistory(label: delta > 0 ? "向右旋转" : "向左旋转")
        _ = DocumentOperations.shared.rotatePage(in: doc, at: idx, deltaDegrees: delta)
        refreshDocumentUI(goToIndex: idx)
    }

    // MARK: - 搜索（高亮全部匹配项 + 前后循环跳转）

    func performSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let doc = document, !trimmed.isEmpty else {
            searchResults = []
            searchIndex = 0
            pdfView.highlightedSelections = nil
            pdfView.currentSelection = nil
            updateStatus()
            return
        }
        searchResults = doc.findString(trimmed, withOptions: [.caseInsensitive])
        searchIndex = 0
        for sel in searchResults { sel.color = NSColor.systemYellow.withAlphaComponent(0.45) }
        pdfView.highlightedSelections = searchResults
        if let first = searchResults.first {
            pdfView.setCurrentSelection(first, animate: true)
            pdfView.go(to: first)
        }
        updateStatus()
    }

    func navigateSearch(forward: Bool) {
        guard !searchResults.isEmpty else { return }
        searchIndex = (searchIndex + (forward ? 1 : -1) + searchResults.count) % searchResults.count
        let sel = searchResults[searchIndex]
        pdfView.setCurrentSelection(sel, animate: true)
        pdfView.go(to: sel)
        updateStatus()
    }

    // MARK: - 撤销 / 重做

    func undoLast() {
        guard let data = history.undo(currentDocument: document) else { return }
        restore(from: data)
    }

    func redoLast() {
        guard let data = history.redo(currentDocument: document) else { return }
        restore(from: data)
    }

    private func pushHistory(label: String) {
        history.push(document: document, label: label)
    }

    private func restore(from data: Data) {
        guard let doc = PDFDocument(data: data) else { return }
        replaceDocumentKeepingPage(doc)
    }

    // MARK: - 状态栏与弹窗辅助

    @objc private func pageChanged() { updateStatus() }

    private func updateStatus() {
        let total = document?.pageCount ?? 0
        var index = 0
        if let page = pdfView.currentPage, let doc = document {
            index = doc.index(for: page)
        }
        var searchText = ""
        if !searchResults.isEmpty {
            searchText = "搜索 \(searchIndex + 1)/\(searchResults.count)"
        }
        statusBar.update(page: total > 0 ? index + 1 : 0, total: total,
                         scale: pdfView.scaleFactor, search: searchText)
    }

    private func showInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private func promptInput(title: String, message: String, defaultValue: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultValue
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
