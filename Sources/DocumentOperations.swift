import AppKit
import PDFKit

/// 水印配置
struct WatermarkConfig {
    var text: String
    var fontSize: CGFloat = 48
    var opacity: CGFloat = 0.22
    var angleDegrees: CGFloat = -35
    var color: NSColor = .systemGray
    /// nil 表示全部页面
    var pageIndices: [Int]? = nil
}

/// 可持久化且可随时移除的水印标注（保存重开后仍可通过「移除水印」一键清除）
final class WatermarkPDFAnnotation: PDFAnnotation {
    let watermarkText: String
    let watermarkFontSize: CGFloat
    let watermarkOpacity: CGFloat
    let watermarkAngleDegrees: CGFloat
    let watermarkColor: NSColor

    init(bounds: CGRect, config: WatermarkConfig) {
        self.watermarkText = config.text
        self.watermarkFontSize = config.fontSize
        self.watermarkOpacity = max(0.05, min(1.0, config.opacity))
        self.watermarkAngleDegrees = config.angleDegrees
        self.watermarkColor = config.color
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
        self.contents = "\(DocumentOperations.watermarkMarkerPrefix)|\(config.text)"
        self.shouldPrint = true
        self.shouldDisplay = true
    }

    required init?(coder: NSCoder) {
        self.watermarkText = ""
        self.watermarkFontSize = 48
        self.watermarkOpacity = 0.22
        self.watermarkAngleDegrees = -35
        self.watermarkColor = .systemGray
        super.init(coder: coder)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard !watermarkText.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: watermarkAngleDegrees * .pi / 180.0)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: watermarkFontSize),
            .foregroundColor: watermarkColor.withAlphaComponent(watermarkOpacity)
        ]
        let nsStr = watermarkText as NSString
        let size = nsStr.size(withAttributes: attrs)
        nsStr.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attrs)

        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 页眉 / 页脚配置
struct HeaderFooterConfig {
    var headerText: String = ""
    var footerText: String = ""
    var includePageNumbers: Bool = true
    var fontSize: CGFloat = 10
    var color: NSColor = .darkGray
    var margin: CGFloat = 24
}

/// 图片导出格式
enum ImageExportFormat: String, CaseIterable {
    case png = "PNG"
    case jpeg = "JPEG"

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }
}

/// 文档属性快照
struct DocumentInfo {
    var title: String
    var author: String
    var subject: String
    var keywords: String
    var pageCount: Int
    var pageSizeDescription: String
    var versionString: String
    var isEncrypted: Bool
    var isLocked: Bool
    var fileSizeBytes: Int64?
}

/// 主流 PDF 文档与页面级核心操作引擎（全部无 UI 依赖，便于自动化测试）
final class DocumentOperations {

    static let shared = DocumentOperations()
    private init() {}

    // MARK: - 页码范围解析

    /// 解析形如 "1-3, 5, 7-9" 的 1-based 页码字符串，返回去重且升序的 0-based 索引
    func parsePageRange(_ input: String, pageCount: Int) -> [Int] {
        guard pageCount > 0 else { return [] }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Array(0..<pageCount) }

        var result = Set<Int>()
        let parts = trimmed.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == ";" })
        for rawPart in parts {
            let part = rawPart.trimmingCharacters(in: .whitespaces)
            if part.isEmpty { continue }
            if part.contains("-") {
                let bounds = part.split(separator: "-", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                if bounds.count == 2, let start = Int(bounds[0]), let end = Int(bounds[1]) {
                    let lo = max(1, min(start, end))
                    let hi = min(pageCount, max(start, end))
                    if lo <= hi {
                        for p in lo...hi { result.insert(p - 1) }
                    }
                }
            } else if let single = Int(part), single >= 1, single <= pageCount {
                result.insert(single - 1)
            }
        }
        return result.sorted()
    }

    // MARK: - 页面组织（增 / 删 / 复制 / 旋转 / 重排）

    /// 生成指定尺寸的空白 PDFPage（默认 A4: 595 x 842）
    func createBlankPage(size: CGSize = CGSize(width: 595, height: 842)) -> PDFPage? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()
        return PDFDocument(data: data as Data)?.page(at: 0)
    }

    @discardableResult
    func insertBlankPage(in document: PDFDocument, at index: Int, size: CGSize? = nil) -> Bool {
        let targetSize = size ?? document.page(at: max(0, min(index, document.pageCount - 1)))?.bounds(for: .mediaBox).size ?? CGSize(width: 595, height: 842)
        guard let blank = createBlankPage(size: targetSize) else { return false }
        let safeIndex = max(0, min(index, document.pageCount))
        document.insert(blank, at: safeIndex)
        return true
    }

    @discardableResult
    func duplicatePage(in document: PDFDocument, at index: Int) -> Bool {
        guard index >= 0, index < document.pageCount,
              let sourcePage = document.page(at: index),
              let pageData = sourcePage.dataRepresentation,
              let copiedDoc = PDFDocument(data: pageData),
              let copiedPage = copiedDoc.page(at: 0) else { return false }
        document.insert(copiedPage, at: index + 1)
        return true
    }

    /// 删除指定页（至少保留 1 页，避免文档为空）
    @discardableResult
    func deletePage(in document: PDFDocument, at index: Int) -> Bool {
        guard document.pageCount > 1, index >= 0, index < document.pageCount else { return false }
        document.removePage(at: index)
        return true
    }

    @discardableResult
    func rotatePage(in document: PDFDocument, at index: Int, deltaDegrees: Int) -> Int? {
        guard index >= 0, index < document.pageCount, let page = document.page(at: index) else { return nil }
        let normalized = ((page.rotation + deltaDegrees) % 360 + 360) % 360
        page.rotation = normalized
        return normalized
    }

    @discardableResult
    func movePage(in document: PDFDocument, from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        guard sourceIndex >= 0, sourceIndex < document.pageCount,
              destinationIndex >= 0, destinationIndex < document.pageCount,
              sourceIndex != destinationIndex else { return false }
        document.exchangePage(at: sourceIndex, withPageAt: destinationIndex)
        return true
    }

    // MARK: - 提取 / 合并 / 拆分

    /// 提取指定页（0-based 索引）为新 PDFDocument
    func extractPages(from document: PDFDocument, indices: [Int]) -> PDFDocument? {
        let valid = indices.filter { $0 >= 0 && $0 < document.pageCount }
        guard !valid.isEmpty else { return nil }
        let out = PDFDocument()
        for idx in valid {
            if let page = document.page(at: idx),
               let pageData = page.dataRepresentation,
               let copy = PDFDocument(data: pageData)?.page(at: 0) {
                out.insert(copy, at: out.pageCount)
            } else if let page = document.page(at: idx) {
                out.insert(page, at: out.pageCount)
            }
        }
        return out.pageCount > 0 ? out : nil
    }

    /// 合并多个 PDFDocument 为单个新文档
    func mergeDocuments(_ documents: [PDFDocument]) -> PDFDocument? {
        let validDocs = documents.filter { $0.pageCount > 0 }
        guard !validDocs.isEmpty else { return nil }
        let merged = PDFDocument()
        for doc in validDocs {
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                if let pageData = page.dataRepresentation,
                   let copy = PDFDocument(data: pageData)?.page(at: 0) {
                    merged.insert(copy, at: merged.pageCount)
                } else {
                    merged.insert(page, at: merged.pageCount)
                }
            }
        }
        return merged.pageCount > 0 ? merged : nil
    }

    /// 按固定页数拆分文档为多个 PDFDocument
    func splitDocument(_ document: PDFDocument, pagesPerChunk: Int) -> [PDFDocument] {
        guard document.pageCount > 0, pagesPerChunk > 0 else { return [] }
        var chunks: [PDFDocument] = []
        var start = 0
        while start < document.pageCount {
            let end = min(start + pagesPerChunk, document.pageCount)
            let indices = Array(start..<end)
            if let sub = extractPages(from: document, indices: indices) {
                chunks.append(sub)
            }
            start = end
        }
        return chunks
    }

    // MARK: - 批量水印（可持久化、可随时一键移除）

    static let watermarkMarkerPrefix = "__PDFSTUDIO_WATERMARK__"

    static func isWatermarkAnnotation(_ annot: PDFAnnotation) -> Bool {
        if annot is WatermarkPDFAnnotation { return true }
        if annot.type == "Watermark" { return true }
        if let c = annot.contents, c.hasPrefix(watermarkMarkerPrefix) { return true }
        return false
    }

    /// 添加可移除水印标注（不破坏原文矢量排版，保存重开后仍可一键移除）
    func addWatermark(to document: PDFDocument, config: WatermarkConfig) -> PDFDocument? {
        let trimmed = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, document.pageCount > 0 else { return nil }

        var cleanConfig = config
        cleanConfig.text = trimmed
        let targetSet = Set(config.pageIndices ?? Array(0..<document.pageCount))

        for i in 0..<document.pageCount where targetSet.contains(i) {
            guard let page = document.page(at: i) else { continue }
            let pageBox = page.bounds(for: .mediaBox)
            let annot = WatermarkPDFAnnotation(bounds: pageBox, config: cleanConfig)
            page.addAnnotation(annot)
        }
        return document
    }

    /// 移除文档中所有水印标注（兼容本应用保存的水印及标准 PDF /Watermark 标注），返回移除数量
    @discardableResult
    func removeWatermarks(from document: PDFDocument, pageIndices: [Int]? = nil) -> Int {
        let targetSet = Set(pageIndices ?? Array(0..<document.pageCount))
        var removed = 0
        for i in 0..<document.pageCount where targetSet.contains(i) {
            guard let page = document.page(at: i) else { continue }
            let watermarks = page.annotations.filter { Self.isWatermarkAnnotation($0) }
            for wm in watermarks {
                page.removeAnnotation(wm)
                removed += 1
            }
        }
        return removed
    }

    // MARK: - 批量页眉 / 页脚 / 页码

    func addHeaderFooter(to document: PDFDocument, config: HeaderFooterConfig) -> PDFDocument? {
        guard document.pageCount > 0 else { return nil }
        let hasHeader = !config.headerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasFooter = !config.footerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || config.includePageNumbers
        guard hasHeader || hasFooter else { return nil }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var defaultBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else { return nil }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: config.fontSize),
            .foregroundColor: config.color
        ]

        var savedWatermarksByPage: [Int: [PDFAnnotation]] = [:]

        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            var pageBox = page.bounds(for: .mediaBox)
            let boxData = NSData(bytes: &pageBox, length: MemoryLayout<CGRect>.size)
            let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
            ctx.beginPDFPage(pageInfo)

            let watermarks = page.annotations.filter { Self.isWatermarkAnnotation($0) }
            if !watermarks.isEmpty { savedWatermarksByPage[i] = watermarks }
            for wm in watermarks { page.removeAnnotation(wm) }
            page.draw(with: .mediaBox, to: ctx)
            for wm in watermarks { page.addAnnotation(wm) }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

            if hasHeader {
                let text = config.headerText as NSString
                let size = text.size(withAttributes: attrs)
                text.draw(at: NSPoint(x: pageBox.midX - size.width / 2,
                                      y: pageBox.maxY - config.margin - size.height),
                          withAttributes: attrs)
            }

            if hasFooter {
                var footerParts: [String] = []
                let customFooter = config.footerText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !customFooter.isEmpty { footerParts.append(customFooter) }
                if config.includePageNumbers {
                    footerParts.append("第 \(i + 1) / \(document.pageCount) 页")
                }
                let footerStr = footerParts.joined(separator: "  ·  ") as NSString
                let size = footerStr.size(withAttributes: attrs)
                footerStr.draw(at: NSPoint(x: pageBox.midX - size.width / 2,
                                           y: pageBox.minY + config.margin),
                               withAttributes: attrs)
            }

            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        guard let result = PDFDocument(data: data as Data) else { return nil }
        for (pageIdx, wms) in savedWatermarksByPage {
            if let outPage = result.page(at: pageIdx) {
                for wm in wms { outPage.addAnnotation(wm) }
            }
        }
        preserveMetadataAndOutlines(from: document, to: result)
        return result
    }

    // MARK: - 加密保存

    @discardableResult
    func encryptAndWrite(document: PDFDocument,
                         to url: URL,
                         userPassword: String,
                         ownerPassword: String) -> Bool {
        var options: [PDFDocumentWriteOption: Any] = [:]
        if !userPassword.isEmpty {
            options[.userPasswordOption] = userPassword
        }
        let effectiveOwner = ownerPassword.isEmpty ? userPassword : ownerPassword
        if !effectiveOwner.isEmpty {
            options[.ownerPasswordOption] = effectiveOwner
        }
        return document.write(to: url, withOptions: options)
    }

    // MARK: - 导出图片 / 纯文本 / 标注摘要

    /// 将指定页面导出为 PNG 或 JPEG 文件，返回生成的文件 URL 列表
    func exportImages(from document: PDFDocument,
                      pageIndices: [Int]? = nil,
                      format: ImageExportFormat = .png,
                      dpi: CGFloat = 144,
                      baseName: String = "page",
                      toDirectory directory: URL) throws -> [URL] {
        let indices = (pageIndices ?? Array(0..<document.pageCount))
            .filter { $0 >= 0 && $0 < document.pageCount }
        guard !indices.isEmpty else { return [] }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scale = max(1.0, dpi / 72.0)
        var writtenURLs: [URL] = []

        for idx in indices {
            guard let page = document.page(at: idx),
                  let cgImage = OCRService.shared.renderPageToCGImage(page, scale: scale) else { continue }
            let rep = NSBitmapImageRep(cgImage: cgImage)
            let data: Data?
            switch format {
            case .png:
                data = rep.representation(using: .png, properties: [:])
            case .jpeg:
                data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
            }
            guard let imageData = data else { continue }
            let fileURL = directory.appendingPathComponent("\(baseName)_\(idx + 1).\(format.fileExtension)")
            try imageData.write(to: fileURL)
            writtenURLs.append(fileURL)
        }
        return writtenURLs
    }

    /// 导出全文纯文本
    func exportPlainText(from document: PDFDocument) -> String {
        var pages: [String] = []
        for i in 0..<document.pageCount {
            let pageText = document.page(at: i)?.string ?? ""
            pages.append("=== 第 \(i + 1) 页 ===\n\(pageText)")
        }
        return pages.joined(separator: "\n\n")
    }

    /// 导出全部标注的 Markdown 摘要
    func exportAnnotationsSummary(from document: PDFDocument, documentTitle: String = "PDF 文档") -> String {
        var lines: [String] = ["# \(documentTitle) — 标注摘要", ""]
        var totalCount = 0

        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let annots = page.annotations.filter {
                $0.type != "Widget" && $0.type != "Link" && $0.type != "Popup"
                    && !Self.isWatermarkAnnotation($0)
            }
            guard !annots.isEmpty else { continue }
            lines.append("## 第 \(i + 1) 页")
            for annot in annots {
                totalCount += 1
                let label = annotationDisplayName(annot.type)
                let content = (annot.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                if content.isEmpty {
                    lines.append("- **[\(label)]** （无文字内容）")
                } else {
                    lines.append("- **[\(label)]** \(content)")
                }
            }
            lines.append("")
        }

        if totalCount == 0 {
            lines.append("（当前文档暂无标注）")
        }
        return lines.joined(separator: "\n")
    }

    func annotationDisplayName(_ type: String?) -> String {
        switch type {
        case "Highlight": return "高亮"
        case "Underline": return "下划线"
        case "StrikeOut": return "删除线"
        case "Ink": return "画笔"
        case "Line": return "直线/箭头"
        case "Square": return "矩形"
        case "Circle": return "椭圆"
        case "Text": return "便签"
        case "FreeText": return "文本框"
        case "Stamp": return "图章"
        case "Redact": return "密文遮盖"
        default: return type ?? "标注"
        }
    }

    // MARK: - 文档元数据与书签管理

    func documentInfo(of document: PDFDocument, url: URL? = nil) -> DocumentInfo {
        let attrs = document.documentAttributes ?? [:]
        let title = attrs[PDFDocumentAttribute.titleAttribute] as? String ?? ""
        let author = attrs[PDFDocumentAttribute.authorAttribute] as? String ?? ""
        let subject = attrs[PDFDocumentAttribute.subjectAttribute] as? String ?? ""
        let keywords: String
        if let kwArray = attrs[PDFDocumentAttribute.keywordsAttribute] as? [String] {
            keywords = kwArray.joined(separator: ", ")
        } else if let kwStr = attrs[PDFDocumentAttribute.keywordsAttribute] as? String {
            keywords = kwStr
        } else {
            keywords = ""
        }

        let sizeDesc: String
        if let firstPage = document.page(at: 0) {
            let b = firstPage.bounds(for: .mediaBox)
            let wMM = Int((b.width / 72.0 * 25.4).rounded())
            let hMM = Int((b.height / 72.0 * 25.4).rounded())
            sizeDesc = "\(Int(b.width)) × \(Int(b.height)) pt (\(wMM) × \(hMM) mm)"
        } else {
            sizeDesc = "未知"
        }

        var fileSize: Int64? = nil
        if let url, let res = try? FileManager.default.attributesOfItem(atPath: url.path),
           let num = res[.size] as? NSNumber {
            fileSize = num.int64Value
        }

        return DocumentInfo(
            title: title,
            author: author,
            subject: subject,
            keywords: keywords,
            pageCount: document.pageCount,
            pageSizeDescription: sizeDesc,
            versionString: "\(document.majorVersion).\(document.minorVersion)",
            isEncrypted: document.isEncrypted,
            isLocked: document.isLocked,
            fileSizeBytes: fileSize
        )
    }

    func updateMetadata(of document: PDFDocument, title: String, author: String, subject: String, keywords: String) {
        var attrs = document.documentAttributes ?? [:]
        attrs[PDFDocumentAttribute.titleAttribute] = title
        attrs[PDFDocumentAttribute.authorAttribute] = author
        attrs[PDFDocumentAttribute.subjectAttribute] = subject
        let kwList = keywords.split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        attrs[PDFDocumentAttribute.keywordsAttribute] = kwList
        document.documentAttributes = attrs
    }

    @discardableResult
    func addBookmark(to document: PDFDocument, title: String, pageIndex: Int) -> PDFOutline? {
        guard pageIndex >= 0, pageIndex < document.pageCount,
              let page = document.page(at: pageIndex) else { return nil }
        let root: PDFOutline
        if let existing = document.outlineRoot {
            root = existing
        } else {
            root = PDFOutline()
            document.outlineRoot = root
        }
        let item = PDFOutline()
        item.label = title.isEmpty ? "第 \(pageIndex + 1) 页" : title
        let bounds = page.bounds(for: .mediaBox)
        item.destination = PDFDestination(page: page, at: NSPoint(x: 0, y: bounds.maxY))
        root.insertChild(item, at: root.numberOfChildren)
        return item
    }

    @discardableResult
    func removeBookmark(_ outline: PDFOutline) -> Bool {
        guard outline.parent != nil else { return false }
        outline.removeFromParent()
        return true
    }

    /// 在文档页面重建后无损保留元数据（标题/作者/主题/关键词）与书签大纲树（自动重映射目标页）
    func preserveMetadataAndOutlines(from source: PDFDocument, to target: PDFDocument) {
        if let attrs = source.documentAttributes, !attrs.isEmpty {
            target.documentAttributes = attrs
        }
        guard let oldRoot = source.outlineRoot, oldRoot.numberOfChildren > 0 else { return }
        func cloneOutline(_ node: PDFOutline) -> PDFOutline {
            let copy = PDFOutline()
            copy.label = node.label
            copy.isOpen = node.isOpen
            if let dest = node.destination, let oldPage = dest.page {
                let idx = source.index(for: oldPage)
                if idx >= 0, idx < target.pageCount, let newPage = target.page(at: idx) {
                    copy.destination = PDFDestination(page: newPage, at: dest.point)
                }
            } else if let action = node.action {
                copy.action = action
            }
            for i in 0..<node.numberOfChildren {
                if let child = node.child(at: i) {
                    copy.insertChild(cloneOutline(child), at: copy.numberOfChildren)
                }
            }
            return copy
        }
        target.outlineRoot = cloneOutline(oldRoot)
    }
}
