import AppKit
import PDFKit
import UniformTypeIdentifiers

// MARK: - 手写签名板（支持绘制并自动保存复用）

final class SignatureCanvasView: NSView {
    var strokes: [[CGPoint]] = []
    private var currentStroke: [CGPoint] = []
    var inkColor: NSColor = .black
    var lineWidth: CGFloat = 2.6

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        currentStroke = [p]
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        currentStroke.append(p)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if currentStroke.count > 1 {
            strokes.append(currentStroke)
        }
        currentStroke.removeAll()
        needsDisplay = true
    }

    func clear() {
        strokes.removeAll()
        currentStroke.removeAll()
        needsDisplay = true
    }

    var isEmpty: Bool { strokes.isEmpty && currentStroke.isEmpty }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.white.setFill()
        bounds.fill()

        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        border.stroke()

        // 底部签名参考线
        NSColor.lightGray.withAlphaComponent(0.5).setStroke()
        let guide = NSBezierPath()
        guide.move(to: NSPoint(x: 24, y: 36))
        guide.line(to: NSPoint(x: bounds.width - 24, y: 36))
        let dash: [CGFloat] = [4, 4]
        guide.setLineDash(dash, count: 2, phase: 0)
        guide.stroke()

        inkColor.setStroke()
        for stroke in strokes + (currentStroke.count > 1 ? [currentStroke] : []) {
            let path = NSBezierPath()
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: stroke[0])
            for p in stroke.dropFirst() { path.line(to: p) }
            path.stroke()
        }
    }

    /// 导出透明底高清签名图片
    func renderTransparentImage() -> NSImage? {
        guard !strokes.isEmpty else { return nil }
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        inkColor.setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: stroke[0])
            for p in stroke.dropFirst() { path.line(to: p) }
            path.stroke()
        }
        image.unlockFocus()
        return image
    }
}

final class SignaturePanel: NSWindowController, NSWindowDelegate {
    static let savedKey = "savedSignaturePNG"
    var onConfirm: ((NSImage) -> Void)?

    let canvas = SignatureCanvasView(frame: NSRect(x: 18, y: 58, width: 424, height: 180))
    let colorWell = NSColorWell(frame: NSRect(x: 18, y: 18, width: 34, height: 24))
    private var savedImage: NSImage?

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 276),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = "手写签名"
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }

        let hint = NSTextField(labelWithString: "在下方使用鼠标或触控板绘制签名：")
        hint.frame = NSRect(x: 18, y: 244, width: 320, height: 20)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        content.addSubview(hint)

        content.addSubview(canvas)

        colorWell.color = .black
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        content.addSubview(colorWell)

        let clearBtn = NSButton(title: "清除", target: self, action: #selector(clearCanvas))
        clearBtn.frame = NSRect(x: 62, y: 16, width: 64, height: 28)
        content.addSubview(clearBtn)

        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let img = NSImage(data: data) {
            savedImage = img
            let reuseBtn = NSButton(title: "使用上次签名", target: self, action: #selector(useSaved))
            reuseBtn.frame = NSRect(x: 132, y: 16, width: 108, height: 28)
            content.addSubview(reuseBtn)
        }

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 306, y: 16, width: 64, height: 28)
        content.addSubview(cancel)

        let ok = NSButton(title: "插入签名", target: self, action: #selector(okAction))
        ok.frame = NSRect(x: 374, y: 16, width: 72, height: 28)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        content.addSubview(ok)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    @objc private func colorChanged() { canvas.inkColor = colorWell.color; canvas.needsDisplay = true }
    @objc private func clearCanvas() { canvas.clear() }

    @objc private func useSaved() {
        if let savedImage { onConfirm?(savedImage) }
        finish()
    }

    func simulateConfirm() {
        if let img = canvas.renderTransparentImage() {
            onConfirm?(img)
        }
    }

    @objc private func okAction() {
        if let img = canvas.renderTransparentImage() {
            if let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                UserDefaults.standard.set(png, forKey: Self.savedKey)
            }
            onConfirm?(img)
        }
        finish()
    }

    @objc private func cancelAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}

// MARK: - 图章选择弹窗

final class StampPickerPanel: NSWindowController, NSWindowDelegate {
    var onSelect: ((String, NSColor) -> Void)?

    let customField = NSTextField(frame: NSRect(x: 18, y: 54, width: 220, height: 24))
    let colorWell = NSColorWell(frame: NSRect(x: 246, y: 54, width: 34, height: 24))

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 210),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = "选择或自定义图章"
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }

        let titleLabel = NSTextField(labelWithString: "预设图章：")
        titleLabel.frame = NSRect(x: 18, y: 176, width: 120, height: 20)
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        content.addSubview(titleLabel)

        for (i, preset) in StampPreset.allCases.enumerated() {
            let col = i % 3
            let row = i / 3
            let b = NSButton(title: preset.rawValue, target: self, action: #selector(presetTapped(_:)))
            b.frame = NSRect(x: 18 + col * 116, y: 136 - row * 38, width: 108, height: 30)
            b.bezelStyle = .rounded
            b.contentTintColor = preset.color
            b.tag = i
            content.addSubview(b)
        }

        customField.placeholderString = "或输入自定义图章文字…"
        content.addSubview(customField)
        colorWell.color = .systemRed
        content.addSubview(colorWell)

        let customBtn = NSButton(title: "使用自定义", target: self, action: #selector(customTapped))
        customBtn.frame = NSRect(x: 288, y: 52, width: 78, height: 28)
        customBtn.bezelStyle = .rounded
        content.addSubview(customBtn)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 298, y: 14, width: 68, height: 28)
        content.addSubview(cancel)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    @objc private func presetTapped(_ sender: NSButton) {
        let preset = StampPreset.allCases[sender.tag]
        onSelect?(preset.rawValue, preset.color)
        finish()
    }

    func simulateSelectPreset(_ preset: StampPreset) {
        onSelect?(preset.rawValue, preset.color)
    }

    func simulateCustomConfirm() {
        let text = customField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onSelect?(text, colorWell.color)
    }

    @objc private func customTapped() {
        simulateCustomConfirm()
        finish()
    }

    @objc private func cancelAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}

// MARK: - 水印配置弹窗

final class WatermarkPanel: NSWindowController, NSWindowDelegate {
    var onConfirm: ((WatermarkConfig) -> Void)?

    let textField = NSTextField(string: "机密文件")
    let sizeField = NSTextField(string: "48")
    let opacitySlider = NSSlider(value: 0.25, minValue: 0.05, maxValue: 0.85, target: nil, action: nil)
    let angleField = NSTextField(string: "-35")
    let rangeField = NSTextField(string: "")
    let colorWell = NSColorWell()
    private var totalPages: Int = 1

    convenience init(totalPages: Int) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 270),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        self.init(window: window)
        self.totalPages = totalPages
        window.title = "批量添加水印"
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }
        addRow(to: content, y: 222, label: "水印文字：", field: textField)
        addRow(to: content, y: 186, label: "字体大小：", field: sizeField)

        let opLabel = NSTextField(labelWithString: "透明度：")
        opLabel.frame = NSRect(x: 20, y: 150, width: 90, height: 22)
        content.addSubview(opLabel)
        opacitySlider.frame = NSRect(x: 112, y: 150, width: 264, height: 22)
        content.addSubview(opacitySlider)

        addRow(to: content, y: 114, label: "旋转角度：", field: angleField)
        rangeField.placeholderString = "留空为全部 (1-\(totalPages))，例: 1-3, 5"
        addRow(to: content, y: 78, label: "页码范围：", field: rangeField)

        let colorLabel = NSTextField(labelWithString: "颜色：")
        colorLabel.frame = NSRect(x: 20, y: 44, width: 90, height: 22)
        content.addSubview(colorLabel)
        colorWell.frame = NSRect(x: 112, y: 44, width: 40, height: 22)
        colorWell.color = .systemGray
        content.addSubview(colorWell)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 244, y: 12, width: 64, height: 28)
        content.addSubview(cancel)

        let ok = NSButton(title: "应用水印", target: self, action: #selector(okAction))
        ok.frame = NSRect(x: 312, y: 12, width: 72, height: 28)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        content.addSubview(ok)
    }

    private func addRow(to parent: NSView, y: CGFloat, label: String, field: NSTextField) {
        let lbl = NSTextField(labelWithString: label)
        lbl.frame = NSRect(x: 20, y: y, width: 90, height: 22)
        parent.addSubview(lbl)
        field.frame = NSRect(x: 112, y: y, width: 264, height: 24)
        parent.addSubview(field)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    func simulateConfirm() {
        let text = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let size = CGFloat(Double(sizeField.stringValue) ?? 48)
        let angle = CGFloat(Double(angleField.stringValue) ?? -35)
        let rangeStr = rangeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let indices: [Int]? = rangeStr.isEmpty ? nil : DocumentOperations.shared.parsePageRange(rangeStr, pageCount: totalPages)
        let config = WatermarkConfig(
            text: text, fontSize: max(10, size), opacity: CGFloat(opacitySlider.doubleValue),
            angleDegrees: angle, color: colorWell.color, pageIndices: indices
        )
        onConfirm?(config)
    }

    @objc private func okAction() {
        simulateConfirm()
        finish()
    }

    @objc private func cancelAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}

// MARK: - 页眉 / 页脚 / 页码弹窗

final class HeaderFooterPanel: NSWindowController, NSWindowDelegate {
    var onConfirm: ((HeaderFooterConfig) -> Void)?

    let headerField = NSTextField(string: "")
    let footerField = NSTextField(string: "")
    let pageNumCheck = NSButton(checkboxWithTitle: "自动添加页码（第 X / Y 页）", target: nil, action: nil)
    let sizeField = NSTextField(string: "10")

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 210),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = "页眉 / 页脚 / 页码"
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }
        headerField.placeholderString = "可选，例如：项目评审报告"
        footerField.placeholderString = "可选，例如：内部资料"
        pageNumCheck.state = .on

        addRow(to: content, y: 162, label: "页眉文字：", field: headerField)
        addRow(to: content, y: 126, label: "页脚文字：", field: footerField)
        addRow(to: content, y: 90, label: "字号：", field: sizeField)

        pageNumCheck.frame = NSRect(x: 112, y: 54, width: 250, height: 22)
        content.addSubview(pageNumCheck)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 244, y: 12, width: 64, height: 28)
        content.addSubview(cancel)

        let ok = NSButton(title: "应用", target: self, action: #selector(okAction))
        ok.frame = NSRect(x: 312, y: 12, width: 72, height: 28)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        content.addSubview(ok)
    }

    private func addRow(to parent: NSView, y: CGFloat, label: String, field: NSTextField) {
        let lbl = NSTextField(labelWithString: label)
        lbl.frame = NSRect(x: 20, y: y, width: 90, height: 22)
        parent.addSubview(lbl)
        field.frame = NSRect(x: 112, y: y, width: 264, height: 24)
        parent.addSubview(field)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    func simulateConfirm() {
        let cfg = HeaderFooterConfig(
            headerText: headerField.stringValue,
            footerText: footerField.stringValue,
            includePageNumbers: pageNumCheck.state == .on,
            fontSize: max(7, CGFloat(Double(sizeField.stringValue) ?? 10))
        )
        onConfirm?(cfg)
    }

    @objc private func okAction() {
        simulateConfirm()
        finish()
    }

    @objc private func cancelAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}

// MARK: - PDF 加密保护弹窗

final class EncryptPanel: NSWindowController, NSWindowDelegate {
    var onConfirm: ((String, String) -> Void)?

    let userPass = NSSecureTextField()
    let ownerPass = NSSecureTextField()

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 175),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = "加密并另存 PDF"
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }
        let l1 = NSTextField(labelWithString: "打开密码：")
        l1.frame = NSRect(x: 20, y: 122, width: 84, height: 22)
        content.addSubview(l1)
        userPass.frame = NSRect(x: 108, y: 122, width: 256, height: 24)
        userPass.placeholderString = "打开 PDF 时需输入的密码"
        content.addSubview(userPass)

        let l2 = NSTextField(labelWithString: "权限密码：")
        l2.frame = NSRect(x: 20, y: 82, width: 84, height: 22)
        content.addSubview(l2)
        ownerPass.frame = NSRect(x: 108, y: 82, width: 256, height: 24)
        ownerPass.placeholderString = "可选，留空则与打开密码相同"
        content.addSubview(ownerPass)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 228, y: 16, width: 64, height: 28)
        content.addSubview(cancel)

        let ok = NSButton(title: "加密保存…", target: self, action: #selector(okAction))
        ok.frame = NSRect(x: 296, y: 16, width: 78, height: 28)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        content.addSubview(ok)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    func simulateConfirm() {
        let u = userPass.stringValue
        let o = ownerPass.stringValue
        guard !u.isEmpty || !o.isEmpty else { return }
        onConfirm?(u, o)
    }

    @objc private func okAction() {
        simulateConfirm()
        finish()
    }

    @objc private func cancelAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}

// MARK: - 文档属性查看与编辑弹窗

final class DocumentInfoPanel: NSWindowController, NSWindowDelegate {
    var onSave: ((String, String, String, String) -> Void)?

    let titleField = NSTextField()
    let authorField = NSTextField()
    let subjectField = NSTextField()
    let keywordsField = NSTextField()

    convenience init(info: DocumentInfo) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 310),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = "文档属性"
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }
        titleField.stringValue = info.title
        authorField.stringValue = info.author
        subjectField.stringValue = info.subject
        keywordsField.stringValue = info.keywords

        addRow(to: content, y: 262, label: "标题：", field: titleField)
        addRow(to: content, y: 226, label: "作者：", field: authorField)
        addRow(to: content, y: 190, label: "主题：", field: subjectField)
        addRow(to: content, y: 154, label: "关键词：", field: keywordsField)

        let sizeStr = info.fileSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "未保存"
        let metaText = """
        页数：\(info.pageCount) 页    PDF 版本：\(info.versionString)
        首页尺寸：\(info.pageSizeDescription)
        文件大小：\(sizeStr)    加密状态：\(info.isEncrypted ? "已加密" : "未加密")
        """
        let metaLabel = NSTextField(wrappingLabelWithString: metaText)
        metaLabel.frame = NSRect(x: 20, y: 66, width: 390, height: 72)
        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = .secondaryLabelColor
        content.addSubview(metaLabel)

        let cancel = NSButton(title: "关闭", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 268, y: 16, width: 68, height: 28)
        content.addSubview(cancel)

        let ok = NSButton(title: "保存属性", target: self, action: #selector(okAction))
        ok.frame = NSRect(x: 340, y: 16, width: 74, height: 28)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        content.addSubview(ok)
    }

    private func addRow(to parent: NSView, y: CGFloat, label: String, field: NSTextField) {
        let lbl = NSTextField(labelWithString: label)
        lbl.frame = NSRect(x: 20, y: y, width: 74, height: 22)
        parent.addSubview(lbl)
        field.frame = NSRect(x: 98, y: y, width: 312, height: 24)
        parent.addSubview(field)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    func simulateSave() {
        onSave?(titleField.stringValue, authorField.stringValue, subjectField.stringValue, keywordsField.stringValue)
    }

    @objc private func okAction() {
        simulateSave()
        finish()
    }

    @objc private func cancelAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}

// MARK: - OCR 识别结果弹窗

final class OCRResultPanel: NSWindowController, NSWindowDelegate {
    let textView = NSTextView()

    convenience init(title: String, text: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 380),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = title
        window.center()
        window.delegate = self

        guard let content = window.contentView else { return }

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 56, width: 508, height: 308))
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        scroll.borderType = .bezelBorder
        textView.frame = NSRect(x: 0, y: 0, width: 506, height: 308)
        textView.autoresizingMask = [.width]
        textView.font = .systemFont(ofSize: 13)
        textView.string = text.isEmpty ? "（未识别到文字）" : text
        scroll.documentView = textView
        content.addSubview(scroll)

        let copyBtn = NSButton(title: "复制全部", target: self, action: #selector(copyAll))
        copyBtn.frame = NSRect(x: 16, y: 16, width: 88, height: 28)
        content.addSubview(copyBtn)

        let exportBtn = NSButton(title: "导出 TXT…", target: self, action: #selector(exportTXT))
        exportBtn.frame = NSRect(x: 110, y: 16, width: 92, height: 28)
        content.addSubview(exportBtn)

        let closeBtn = NSButton(title: "完成", target: self, action: #selector(closeAction))
        closeBtn.frame = NSRect(x: 452, y: 16, width: 72, height: 28)
        closeBtn.bezelStyle = .rounded
        closeBtn.keyEquivalent = "\r"
        content.addSubview(closeBtn)
    }

    func presentModally() { NSApp.runModal(for: window!) }

    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
    }

    @objc private func exportTXT() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.plainText]
        panel.nameFieldStringValue = "OCR识别结果.txt"
        if panel.runModal() == .OK, let url = panel.url {
            try? textView.string.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @objc private func closeAction() { finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }
    private func finish() { NSApp.stopModal(); window?.close() }
}
