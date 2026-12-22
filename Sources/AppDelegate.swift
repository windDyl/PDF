import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var windowController: NSWindowController?
    private var mainVC: MainViewController?
    private var statusItem: NSStatusItem?
    private var recentMenu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = MainViewController()
        self.mainVC = main

        let window = NSWindow(contentViewController: main)
        window.title = "PDF Studio"
        window.setContentSize(NSSize(width: 1320, height: 840))
        window.minSize = NSSize(width: 860, height: 580)
        window.center()
        window.tabbingMode = .disallowed

        let wc = NSWindowController(window: window)
        wc.showWindow(nil)
        windowController = wc

        buildMenu()
        setupStatusBar()
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 关闭窗口后不退出，保留菜单栏图标常驻
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { mainVC?.openDocument(url: url) }
    }

    // MARK: - 菜单

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 PDF Studio", action: #selector(showAbout(_:)), keyEquivalent: "").target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 PDF Studio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "H")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 PDF Studio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "打开…", action: #selector(openFile(_:)), keyEquivalent: "o").target = self
        fileMenu.addItem(withTitle: "保存", action: #selector(saveFile(_:)), keyEquivalent: "s").target = self
        fileMenu.addItem(withTitle: "另存为…", action: #selector(saveFileAs(_:)), keyEquivalent: "S").target = self
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "导出为图片…", action: #selector(exportImages(_:)), keyEquivalent: "").target = self
        fileMenu.addItem(withTitle: "导出全文纯文本…", action: #selector(exportText(_:)), keyEquivalent: "").target = self
        fileMenu.addItem(withTitle: "加密保护并另存…", action: #selector(encryptPDF(_:)), keyEquivalent: "").target = self
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "文档属性…", action: #selector(docInfo(_:)), keyEquivalent: "i").target = self
        fileMenu.addItem(withTitle: "打印…", action: #selector(printFile(_:)), keyEquivalent: "p").target = self
        addMenu("文件", menu: fileMenu, to: mainMenu)

        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: #selector(undoAction(_:)), keyEquivalent: "z").target = self
        editMenu.addItem(withTitle: "重做", action: #selector(redoAction(_:)), keyEquivalent: "Z").target = self
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "复制", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
        editMenu.addItem(withTitle: "全选", action: NSSelectorFromString("selectAll:"), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "查找…", action: #selector(findAction(_:)), keyEquivalent: "f").target = self
        editMenu.addItem(withTitle: "查找下一个", action: #selector(findNextAction(_:)), keyEquivalent: "g").target = self
        editMenu.addItem(withTitle: "查找上一个", action: #selector(findPrevAction(_:)), keyEquivalent: "G").target = self
        addMenu("编辑", menu: editMenu, to: mainMenu)

        let pageMenu = NSMenu(title: "页面与工具")
        pageMenu.addItem(withTitle: "向右旋转", action: #selector(rotateRight(_:)), keyEquivalent: "r").target = self
        pageMenu.addItem(withTitle: "向左旋转", action: #selector(rotateLeft(_:)), keyEquivalent: "R").target = self
        pageMenu.addItem(NSMenuItem.separator())
        pageMenu.addItem(withTitle: "插入空白页", action: #selector(insertBlank(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "复制当前页", action: #selector(duplicatePage(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "删除当前页", action: #selector(deletePage(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(NSMenuItem.separator())
        pageMenu.addItem(withTitle: "提取页面…", action: #selector(extractPages(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "合并 PDF…", action: #selector(mergePDF(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "拆分 PDF…", action: #selector(splitPDF(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(NSMenuItem.separator())
        pageMenu.addItem(withTitle: "添加水印…", action: #selector(addWatermark(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "移除水印", action: #selector(removeWatermark(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "页眉 / 页脚 / 页码…", action: #selector(addHeaderFooter(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "OCR 识别当前页…", action: #selector(ocrCurrentPage(_:)), keyEquivalent: "").target = self
        pageMenu.addItem(withTitle: "OCR 识别全文…", action: #selector(ocrFullDocument(_:)), keyEquivalent: "").target = self
        addMenu("页面", menu: pageMenu, to: mainMenu)

        let viewMenu = NSMenu(title: "视图")
        viewMenu.addItem(withTitle: "放大", action: #selector(zoomIn(_:)), keyEquivalent: "+").target = self
        viewMenu.addItem(withTitle: "缩小", action: #selector(zoomOut(_:)), keyEquivalent: "-").target = self
        viewMenu.addItem(withTitle: "实际大小 (100%)", action: #selector(actualSize(_:)), keyEquivalent: "0").target = self
        viewMenu.addItem(withTitle: "适应宽度", action: #selector(fitWidth(_:)), keyEquivalent: "").target = self
        viewMenu.addItem(withTitle: "适应整页", action: #selector(fitPage(_:)), keyEquivalent: "").target = self
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(withTitle: "切换阅读主题（浅色/护眼/夜间）", action: #selector(cycleTheme(_:)), keyEquivalent: "d").target = self
        addMenu("视图", menu: viewMenu, to: mainMenu)

        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: NSSelectorFromString("miniaturize:"), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "关闭", action: NSSelectorFromString("performClose:"), keyEquivalent: "w")
        addMenu("窗口", menu: windowMenu, to: mainMenu)

        let helpMenu = NSMenu(title: "帮助")
        helpMenu.addItem(withTitle: "使用说明", action: #selector(showHelp(_:)), keyEquivalent: "").target = self
        addMenu("帮助", menu: helpMenu, to: mainMenu)

        NSApp.mainMenu = mainMenu
    }

    private func addMenu(_ title: String, menu: NSMenu, to parent: NSMenu) {
        let item = NSMenuItem()
        item.title = title
        item.submenu = menu
        parent.addItem(item)
    }

    // MARK: - 系统菜单栏快捷入口

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "doc.text.fill", accessibilityDescription: "PDF Studio")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "PDF Studio — 快速打开 PDF"
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "打开 PDF…", action: #selector(statusOpenPDF(_:)), keyEquivalent: "o").target = self

        let recentItem = NSMenuItem(title: "最近打开", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        recentItem.submenu = submenu
        menu.addItem(recentItem)
        self.recentMenu = submenu

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "显示 PDF Studio", action: #selector(statusShowApp(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出", action: #selector(statusQuit(_:)), keyEquivalent: "q").target = self

        item.menu = menu
        statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard let recentMenu, menu === statusItem?.menu else { return }
        recentMenu.removeAllItems()
        let files = RecentFiles.all()
        if files.isEmpty {
            let empty = NSMenuItem(title: "（暂无记录）", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
        } else {
            for url in files {
                let item = NSMenuItem(title: url.lastPathComponent,
                                      action: #selector(statusOpenRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = url
                item.toolTip = url.path
                recentMenu.addItem(item)
            }
            recentMenu.addItem(NSMenuItem.separator())
            let clear = NSMenuItem(title: "清除最近记录", action: #selector(statusClearRecent(_:)), keyEquivalent: "")
            clear.target = self
            recentMenu.addItem(clear)
        }
    }

    @objc private func statusOpenPDF(_ sender: Any?) { activateApp(); mainVC?.openFilePanel() }
    @objc private func statusOpenRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        activateApp()
        mainVC?.openDocument(url: url)
    }
    @objc private func statusClearRecent(_ sender: Any?) { RecentFiles.clear() }
    @objc private func statusShowApp(_ sender: Any?) { activateApp() }
    @objc private func statusQuit(_ sender: Any?) { NSApp.terminate(nil) }

    private func activateApp() {
        NSApp.activate(ignoringOtherApps: true)
        windowController?.showWindow(nil)
        if windowController?.window?.isMiniaturized == true {
            windowController?.window?.deminiaturize(nil)
        }
    }

    // MARK: - 菜单动作

    @objc private func openFile(_ sender: Any?) { mainVC?.openFilePanel() }
    @objc private func saveFile(_ sender: Any?) { mainVC?.saveDocument(saveAs: false) }
    @objc private func saveFileAs(_ sender: Any?) { mainVC?.saveDocument(saveAs: true) }
    @objc private func printFile(_ sender: Any?) { mainVC?.printDocument() }
    @objc private func undoAction(_ sender: Any?) { mainVC?.undoLast() }
    @objc private func redoAction(_ sender: Any?) { mainVC?.redoLast() }
    @objc private func findAction(_ sender: Any?) { mainVC?.focusSearchField() }
    @objc private func findNextAction(_ sender: Any?) { mainVC?.navigateSearch(forward: true) }
    @objc private func findPrevAction(_ sender: Any?) { mainVC?.navigateSearch(forward: false) }
    @objc private func zoomIn(_ sender: Any?) { mainVC?.handleActionFromMenu(.zoomIn) }
    @objc private func zoomOut(_ sender: Any?) { mainVC?.handleActionFromMenu(.zoomOut) }
    @objc private func actualSize(_ sender: Any?) { mainVC?.handleActionFromMenu(.actualSize) }
    @objc private func fitWidth(_ sender: Any?) { mainVC?.handleActionFromMenu(.fitWidth) }
    @objc private func fitPage(_ sender: Any?) { mainVC?.handleActionFromMenu(.fitPage) }
    @objc private func cycleTheme(_ sender: Any?) { mainVC?.handleActionFromMenu(.cycleTheme) }
    @objc private func rotateRight(_ sender: Any?) { mainVC?.handleActionFromMenu(.rotateRight) }
    @objc private func rotateLeft(_ sender: Any?) { mainVC?.handleActionFromMenu(.rotateLeft) }
    @objc private func insertBlank(_ sender: Any?) { mainVC?.handleActionFromMenu(.insertBlankPage) }
    @objc private func duplicatePage(_ sender: Any?) { mainVC?.handleActionFromMenu(.duplicatePage) }
    @objc private func deletePage(_ sender: Any?) { mainVC?.handleActionFromMenu(.deletePage) }
    @objc private func extractPages(_ sender: Any?) { mainVC?.handleActionFromMenu(.extractPages) }
    @objc private func mergePDF(_ sender: Any?) { mainVC?.handleActionFromMenu(.mergePDF) }
    @objc private func splitPDF(_ sender: Any?) { mainVC?.handleActionFromMenu(.splitPDF) }
    @objc private func addWatermark(_ sender: Any?) { mainVC?.handleActionFromMenu(.watermark) }
    @objc private func removeWatermark(_ sender: Any?) { mainVC?.handleActionFromMenu(.removeWatermark) }
    @objc private func addHeaderFooter(_ sender: Any?) { mainVC?.handleActionFromMenu(.headerFooter) }
    @objc private func ocrCurrentPage(_ sender: Any?) { mainVC?.runOCR(currentPageOnly: true) }
    @objc private func ocrFullDocument(_ sender: Any?) { mainVC?.runOCR(currentPageOnly: false) }
    @objc private func exportImages(_ sender: Any?) { mainVC?.handleActionFromMenu(.exportImages) }
    @objc private func exportText(_ sender: Any?) { mainVC?.handleActionFromMenu(.exportText) }
    @objc private func encryptPDF(_ sender: Any?) { mainVC?.handleActionFromMenu(.encryptPDF) }
    @objc private func docInfo(_ sender: Any?) { mainVC?.handleActionFromMenu(.documentInfo) }

    @objc private func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func showHelp(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "PDF Studio 2.0 使用说明"
        alert.informativeText = """
        阅读与导航：支持单页/连续/双页视图、浅色/护眼/夜间主题、底部页码直跳、缩略图与可编辑书签。
        搜索：⌘F 输入关键词，高亮全部结果，⌘G / ⇧⌘G 或底部箭头逐个跳转。

        标注与审阅：支持高亮、下划线、删除线、画笔、直线、箭头、矩形、椭圆、便签、自由文本、图章、手写签名与橡皮擦。
        选择模式下点击标注可拖拽移动，按 Delete 删除，双击文本/便签可重新编辑。

        内容编辑：支持编辑选中文本、插入图片、涂黑密文（应用后永久销毁底层敏感信息）、批量水印、页眉页脚/页码与 Vision OCR 文字识别。

        页面与安全：支持旋转、插入空白页、复制/删除页、提取/合并/拆分 PDF、导出高清图片/纯文本/标注摘要，以及密码加密保存。
        """
        alert.runModal()
    }
}
