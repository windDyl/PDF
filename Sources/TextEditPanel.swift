import AppKit

/// 文本编辑弹窗：用于【编辑选中文本】/ 自由文本 / 便签 / 双击修改已有文本
final class TextEditPanel: NSWindowController, NSWindowDelegate {

    var onConfirm: ((String, CGFloat, NSColor) -> Void)?
    var onCancel: (() -> Void)?

    let textView = NSTextView()
    let fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let colorWell = NSColorWell()

    convenience init(title: String, text: String, fontSize: CGFloat, color: NSColor = .black) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        self.init(window: window)
        window.title = title
        window.center()
        window.delegate = self
        window.minSize = NSSize(width: 400, height: 230)

        guard let content = window.contentView else { return }

        let hint = NSTextField(labelWithString: "输入或修改内容、字号、颜色（⌘↩ 确认）：")
        hint.frame = NSRect(x: 18, y: 262, width: 420, height: 20)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        content.addSubview(hint)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 60, width: 458, height: 192))
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        scroll.borderType = .bezelBorder
        textView.frame = NSRect(x: 0, y: 0, width: 456, height: 192)
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.font = NSFont.systemFont(ofSize: fontSize)
        textView.textColor = color
        textView.string = text
        textView.focusRingType = .none
        scroll.documentView = textView
        content.addSubview(scroll)

        let fontLabel = NSTextField(labelWithString: "字号")
        fontLabel.frame = NSRect(x: 18, y: 20, width: 34, height: 24)
        content.addSubview(fontLabel)

        fontPopup.frame = NSRect(x: 54, y: 18, width: 72, height: 26)
        let roundedSize = Int(fontSize.rounded())
        var sizes = [9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 36]
        if !sizes.contains(roundedSize), roundedSize >= 6, roundedSize <= 96 {
            sizes.append(roundedSize)
            sizes.sort()
        }
        for size in sizes {
            fontPopup.addItem(withTitle: "\(size)")
        }
        fontPopup.selectItem(withTitle: "\(roundedSize)")
        fontPopup.target = self
        fontPopup.action = #selector(stylePreviewChanged)
        content.addSubview(fontPopup)

        let colorLabel = NSTextField(labelWithString: "颜色")
        colorLabel.frame = NSRect(x: 140, y: 20, width: 34, height: 24)
        content.addSubview(colorLabel)

        colorWell.frame = NSRect(x: 176, y: 20, width: 36, height: 22)
        colorWell.color = color
        colorWell.target = self
        colorWell.action = #selector(stylePreviewChanged)
        content.addSubview(colorWell)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.frame = NSRect(x: 344, y: 16, width: 64, height: 28)
        cancel.keyEquivalent = "\u{1b}"
        content.addSubview(cancel)

        let ok = NSButton(title: "确定", target: self, action: #selector(okAction))
        ok.frame = NSRect(x: 412, y: 16, width: 62, height: 28)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        ok.keyEquivalentModifierMask = [.command]
        content.addSubview(ok)
    }

    func presentModally() {
        window?.makeFirstResponder(textView)
        NSApp.runModal(for: window!)
    }

    var selectedFontSize: CGFloat {
        CGFloat(Int(fontPopup.titleOfSelectedItem ?? "13") ?? 13)
    }

    /// 供自动化 Mock 测试直接触发确认/取消，不阻塞模态循环
    func simulateConfirm() {
        onConfirm?(textView.string, selectedFontSize, colorWell.color)
    }

    func simulateCancel() {
        onCancel?()
    }

    @objc private func stylePreviewChanged() {
        textView.font = NSFont.systemFont(ofSize: selectedFontSize)
        textView.textColor = colorWell.color
    }

    @objc private func okAction() {
        onConfirm?(textView.string, selectedFontSize, colorWell.color)
        finish()
    }

    @objc private func cancelAction() {
        onCancel?()
        finish()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onCancel?()
        finish()
        return false
    }

    private func finish() {
        NSApp.stopModal()
        window?.close()
    }
}
