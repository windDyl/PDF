import AppKit
import CoreText
import PDFKit

/// 自定义图片/签名标注（用于手写签名和插入图片，屏幕预览和导出渲染完全一致）
final class ImagePDFAnnotation: PDFAnnotation {
    let image: NSImage

    init(bounds: CGRect, image: NSImage, label: String = "图片") {
        self.image = image
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
        self.contents = label
    }

    required init?(coder: NSCoder) {
        self.image = NSImage()
        super.init(coder: coder)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        context.saveGState()
        context.draw(cgImage, in: bounds)
        context.restoreGState()
    }
}

/// 自定义图章标注（带双线圆角边框与清晰文字，支持导出时矢量保留）
final class StampPDFAnnotation: PDFAnnotation {
    let stampText: String
    let stampColor: NSColor

    init(bounds: CGRect, text: String, color: NSColor) {
        self.stampText = text
        self.stampColor = color
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
        self.contents = text
        self.color = color
    }

    required init?(coder: NSCoder) {
        self.stampText = "图章"
        self.stampColor = .systemRed
        super.init(coder: coder)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        let outer = bounds.insetBy(dx: 2, dy: 2)
        let inner = bounds.insetBy(dx: 5, dy: 5)

        stampColor.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: outer, xRadius: 6, yRadius: 6).fill()

        stampColor.setStroke()
        let outerPath = NSBezierPath(roundedRect: outer, xRadius: 6, yRadius: 6)
        outerPath.lineWidth = 2.2
        outerPath.stroke()

        let innerPath = NSBezierPath(roundedRect: inner, xRadius: 4, yRadius: 4)
        innerPath.lineWidth = 0.8
        innerPath.stroke()

        let fontSize = max(11, min(20, bounds.height * 0.44))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: stampColor
        ]
        let nsText = stampText as NSString
        let size = nsText.size(withAttributes: attrs)
        nsText.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                    withAttributes: attrs)

        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 负责所有标注的创建/删除/移动/擦除，以及选中文本编辑替换与密文涂黑
final class AnnotationManager {

    static let shared = AnnotationManager()
    private init() {}

    var strokeColor: NSColor = .systemYellow
    var inkColor: NSColor = .systemRed
    var lineWidth: CGFloat = 2.0
    var fontSize: CGFloat = 13.0
    var textColor: NSColor = .black

    /// 供密文标注识别的自定义标记
    static let redactMarker = "__PDFSTUDIO_REDACT__"

    // MARK: - 文本标记：高亮 / 下划线 / 删除线

    @discardableResult
    func addTextMarkup(_ tool: AnnotTool, selection: PDFSelection, color: NSColor) -> Int {
        let subtype: PDFAnnotationSubtype
        switch tool {
        case .highlight: subtype = .highlight
        case .underline: subtype = .underline
        case .strikeOut: subtype = .strikeOut
        default: return 0
        }
        let validLines: [(PDFPage, CGRect)] = selection.selectionsByLine().compactMap { line in
            guard let page = line.pages.first else { return nil }
            let rect = line.bounds(for: page)
            return (rect.width > 1 && rect.height > 1) ? (page, rect) : nil
        }
        guard !validLines.isEmpty else { return 0 }
        willModify("添加标注")

        for (page, rect) in validLines {
            let annot = PDFAnnotation(bounds: rect, forType: subtype, withProperties: nil)
            annot.color = tool == .highlight ? color.withAlphaComponent(0.38) : color
            annot.contents = selection.string ?? ""
            page.addAnnotation(annot)
        }

        notifyChange()
        return validLines.count
    }

    // MARK: - 自由画笔

    @discardableResult
    func addInk(page: PDFPage, points: [CGPoint], color: NSColor, width: CGFloat) -> Bool {
        guard points.count > 1 else { return false }
        willModify("画笔")

        let pagePath = NSBezierPath()
        pagePath.move(to: points[0])
        for p in points.dropFirst() { pagePath.line(to: p) }
        let bounds = pagePath.bounds.insetBy(dx: -width, dy: -width)

        // PDFKit 的 Ink 路径采用相对于 annot.bounds.origin 的局部坐标，必须平移避免松手后笔迹发生双倍偏移
        let localPath = pagePath.copy() as! NSBezierPath
        let translate = AffineTransform(translationByX: -bounds.minX, byY: -bounds.minY)
        localPath.transform(using: translate)
        localPath.lineWidth = width
        localPath.lineCapStyle = .round
        localPath.lineJoinStyle = .round

        let annot = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annot.color = color
        annot.add(localPath)
        let border = PDFBorder()
        border.lineWidth = width
        annot.border = border
        page.addAnnotation(annot)
        notifyChange()
        return true
    }

    /// 将标注矩形约束在页面可视区域内，避免在边缘点击放置时内容被裁切到页面外
    static func clampRect(_ rect: CGRect, to pageBounds: CGRect, margin: CGFloat = 4) -> CGRect {
        let std = rect.standardized
        let maxW = max(10, pageBounds.width - margin * 2)
        let maxH = max(10, pageBounds.height - margin * 2)
        let w = min(std.width, maxW)
        let h = min(std.height, maxH)
        let x = min(max(std.minX, pageBounds.minX + margin), pageBounds.maxX - margin - w)
        let y = min(max(std.minY, pageBounds.minY + margin), pageBounds.maxY - margin - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // MARK: - 直线 / 箭头

    @discardableResult
    func addLine(page: PDFPage, start: CGPoint, end: CGPoint, color: NSColor, width: CGFloat, isArrow: Bool) -> PDFAnnotation? {
        guard hypot(end.x - start.x, end.y - start.y) > 2 else { return nil }
        willModify(isArrow ? "箭头" : "直线")

        let pad = max(12, width * 4)
        let bounds = CGRect(
            x: min(start.x, end.x) - pad,
            y: min(start.y, end.y) - pad,
            width: abs(end.x - start.x) + pad * 2,
            height: abs(end.y - start.y) + pad * 2
        )
        let annot = PDFAnnotation(bounds: bounds, forType: .line, withProperties: nil)
        annot.startPoint = CGPoint(x: start.x - bounds.minX, y: start.y - bounds.minY)
        annot.endPoint = CGPoint(x: end.x - bounds.minX, y: end.y - bounds.minY)
        annot.startLineStyle = .none
        annot.endLineStyle = isArrow ? .closedArrow : .none
        annot.color = color
        annot.contents = isArrow ? "箭头" : "直线"
        let border = PDFBorder()
        border.lineWidth = width
        annot.border = border
        page.addAnnotation(annot)
        notifyChange()
        return annot
    }

    // MARK: - 形状：矩形 / 椭圆

    @discardableResult
    func addShape(page: PDFPage, rect: CGRect, tool: AnnotTool, color: NSColor) -> Bool {
        let std = rect.standardized
        guard std.width > 2, std.height > 2 else { return false }
        willModify(tool == .square ? "矩形" : "椭圆")
        let subtype: PDFAnnotationSubtype = tool == .square ? .square : .circle
        let annot = PDFAnnotation(bounds: std, forType: subtype, withProperties: nil)
        annot.color = color
        annot.setValue(NSColor.clear, forAnnotationKey: .interiorColor)
        let border = PDFBorder()
        border.lineWidth = lineWidth
        annot.border = border
        page.addAnnotation(annot)
        notifyChange()
        return true
    }

    // MARK: - 便签

    @discardableResult
    func addNote(page: PDFPage, at point: CGPoint, color: NSColor, text: String = "备注") -> PDFAnnotation {
        willModify("便签")
        let rect = CGRect(x: point.x - 11, y: point.y - 11, width: 22, height: 22)
        let annot = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
        annot.color = color
        annot.contents = text
        annot.setValue("Note", forAnnotationKey: .iconName)
        page.addAnnotation(annot)
        notifyChange()
        return annot
    }

    // MARK: - 自由文本框

    @discardableResult
    func addFreeText(page: PDFPage, rect: CGRect, text: String, color: NSColor, size: CGFloat? = nil) -> PDFAnnotation {
        willModify("添加文本")
        let effectiveSize = size ?? fontSize
        let clamped = Self.clampRect(rect, to: page.bounds(for: .mediaBox))
        let annot = PDFAnnotation(bounds: clamped, forType: .freeText, withProperties: nil)
        annot.contents = text
        annot.font = NSFont.systemFont(ofSize: effectiveSize)
        annot.fontColor = color
        annot.color = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        annot.border = border
        page.addAnnotation(annot)
        notifyChange()
        return annot
    }

    // MARK: - 图章

    @discardableResult
    func addStamp(page: PDFPage, at point: CGPoint, text: String, color: NSColor) -> PDFAnnotation {
        willModify("图章")
        let width = max(110, CGFloat(text.count) * 20 + 36)
        let height: CGFloat = 42
        let raw = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        let rect = Self.clampRect(raw, to: page.bounds(for: .mediaBox))
        let annot = StampPDFAnnotation(bounds: rect, text: text, color: color)
        page.addAnnotation(annot)
        notifyChange()
        return annot
    }

    // MARK: - 图片 / 签名标注

    @discardableResult
    func addImageAnnotation(page: PDFPage, rect: CGRect, image: NSImage, label: String = "图片") -> PDFAnnotation {
        willModify(label)
        let clamped = Self.clampRect(rect, to: page.bounds(for: .mediaBox))
        let annot = ImagePDFAnnotation(bounds: clamped, image: image, label: label)
        page.addAnnotation(annot)
        notifyChange()
        return annot
    }

    // MARK: - 密文涂黑（标记 + 永久应用）

    @discardableResult
    func addRedaction(page: PDFPage, rect: CGRect) -> PDFAnnotation? {
        let std = rect.standardized
        guard std.width > 3, std.height > 3 else { return nil }
        willModify("标记密文")
        let annot = PDFAnnotation(bounds: std, forType: .square, withProperties: nil)
        annot.color = .systemRed
        annot.interiorColor = NSColor.black.withAlphaComponent(0.75)
        annot.contents = Self.redactMarker
        let border = PDFBorder()
        border.lineWidth = 1.5
        annot.border = border
        page.addAnnotation(annot)
        notifyChange()
        return annot
    }

    /// 永久应用文档中的所有密文遮盖：仅栅格化含密文的页面并绘制纯黑块，保留未涂黑页的原标注/水印及全文档书签与元数据
    func applyRedactions(in document: PDFDocument) -> (document: PDFDocument, appliedCount: Int) {
        var totalRedacts = 0
        for i in 0..<document.pageCount {
            if let page = document.page(at: i) {
                totalRedacts += page.annotations.filter { $0.contents == Self.redactMarker }.count
            }
        }
        guard totalRedacts > 0 else { return (document, 0) }
        willModify("应用密文涂黑")

        let result = PDFDocument()
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let redacts = page.annotations.filter { $0.contents == Self.redactMarker }
            if redacts.isEmpty {
                if let pageData = page.dataRepresentation, let copy = PDFDocument(data: pageData)?.page(at: 0) {
                    result.insert(copy, at: result.pageCount)
                } else {
                    result.insert(page, at: result.pageCount)
                }
                continue
            }

            var pageBox = page.bounds(for: .mediaBox)
            let singleData = NSMutableData()
            guard let consumer = CGDataConsumer(data: singleData as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &pageBox, nil) else { continue }
            let boxData = NSData(bytes: &pageBox, length: MemoryLayout<CGRect>.size)
            let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
            context.beginPDFPage(pageInfo)

            // 暂存可移除水印，避免被密文栅格化烧死
            let watermarks = page.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }
            for wm in watermarks { page.removeAnnotation(wm) }
            for r in redacts { page.removeAnnotation(r) }

            if let cgImage = OCRService.shared.renderPageToCGImage(page, scale: 3.0) {
                context.draw(cgImage, in: pageBox)
            } else {
                page.draw(with: .mediaBox, to: context)
            }
            for wm in watermarks { page.addAnnotation(wm) }

            context.setFillColor(NSColor.black.cgColor)
            for r in redacts {
                context.fill(r.bounds)
            }
            context.endPDFPage()
            context.closePDF()

            if let newPage = PDFDocument(data: singleData as Data)?.page(at: 0) {
                newPage.rotation = page.rotation
                for wm in watermarks { newPage.addAnnotation(wm) }
                result.insert(newPage, at: result.pageCount)
            }
        }

        guard result.pageCount == document.pageCount else { return (document, 0) }
        DocumentOperations.shared.preserveMetadataAndOutlines(from: document, to: result)
        NotificationCenter.default.post(name: .documentDidReplace, object: result)
        return (result, totalRedacts)
    }

    // MARK: - 橡皮擦 & 命中检测 & 拖拽移动

    /// 在页面坐标点查找最上层可交互标注（排除表单 Widget、超链接 Link、系统伴生 Popup 与水印）
    func hitTestAnnotation(at point: CGPoint, on page: PDFPage, tolerance: CGFloat = 6) -> PDFAnnotation? {
        for annot in page.annotations.reversed() {
            if annot.type == "Widget" || annot.type == "Link" || annot.type == "Popup"
                || DocumentOperations.isWatermarkAnnotation(annot) { continue }
            if annot.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                return annot
            }
        }
        return nil
    }

    @discardableResult
    func eraseAnnotation(at point: CGPoint, on page: PDFPage) -> Bool {
        guard let target = hitTestAnnotation(at: point, on: page, tolerance: 8) else { return false }
        remove(target, from: page)
        return true
    }

    func moveAnnotation(_ annot: PDFAnnotation, by delta: CGPoint, on page: PDFPage) {
        guard abs(delta.x) > 0.5 || abs(delta.y) > 0.5 else { return }
        willModify("移动标注")
        annot.bounds = annot.bounds.offsetBy(dx: delta.x, dy: delta.y)
        notifyChange()
    }

    // MARK: - 【重点】选中文本 → 编辑替换（支持单行/跨多行编辑、多尺寸页面无畸变并保留颜色/字号/真实背景色）

    @discardableResult
    func replaceSelectedText(in document: PDFDocument,
                             selection: PDFSelection,
                             with newText: String,
                             fontSize: CGFloat,
                             textColor: NSColor? = nil) -> Int {
        guard let page = selection.pages.first else { return 0 }
        let rawSegments = selection.selectionsByLine().filter { $0.pages.contains(page) }
        guard !rawSegments.isEmpty else { return 0 }

        let (origFont, origColor) = detectedTextStyle(for: selection)
        let finalFont = NSFont(descriptor: origFont.fontDescriptor, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
        let finalColor = textColor ?? origColor

        // 1. 按视觉行从上到下排序，并合并落在同一视觉行上的多个片段
        let sortedSegments = rawSegments.compactMap { seg -> (PDFSelection, CGRect)? in
            let text = (seg.string ?? "").trimmingCharacters(in: .newlines)
            let rect = seg.bounds(for: page)
            guard !text.isEmpty, rect.width > 0.5, rect.height > 0.5 else { return nil }
            return (seg, rect)
        }.sorted { lhs, rhs in
            if abs(lhs.1.midY - rhs.1.midY) > min(lhs.1.height, rhs.1.height) * 0.45 {
                return lhs.1.midY > rhs.1.midY
            }
            return lhs.1.minX < rhs.1.minX
        }
        guard !sortedSegments.isEmpty else { return 0 }

        var groupedSelections: [PDFSelection] = []
        var groupedRects: [CGRect] = []
        for (seg, rect) in sortedSegments {
            if let lastRect = groupedRects.last {
                let vOverlap = min(rect.maxY, lastRect.maxY) - max(rect.minY, lastRect.minY)
                if vOverlap > min(rect.height, lastRect.height) * 0.45 {
                    groupedSelections[groupedSelections.count - 1].add(seg)
                    groupedRects[groupedRects.count - 1] = lastRect.union(rect)
                    continue
                }
            }
            groupedSelections.append(seg.copy() as! PDFSelection)
            groupedRects.append(rect)
        }

        struct LineInfo {
            let segText: String
            let segRect: CGRect
            let fullText: String
            let fullRect: CGRect
            let fullAttr: NSAttributedString
        }

        var lineInfos: [LineInfo] = []
        for seg in groupedSelections {
            let segText = (seg.string ?? "").trimmingCharacters(in: .newlines)
            let segRect = seg.bounds(for: page)
            let fullSel = seg.copy() as! PDFSelection
            fullSel.extendForLineBoundaries()
            let fullText = (fullSel.string ?? "").trimmingCharacters(in: .newlines)
            let fullRect = fullSel.bounds(for: page)
            guard !segText.isEmpty, !fullText.isEmpty, fullRect.width > 0.5, fullRect.height > 0.5 else { continue }
            let rawAttr = normalizedAttributedString(from: fullSel.attributedString, fallbackFont: origFont, fallbackColor: origColor)
            let fullAttr = Self.trimmingNewlines(from: rawAttr)
            lineInfos.append(LineInfo(segText: segText, segRect: segRect, fullText: fullText, fullRect: fullRect, fullAttr: fullAttr))
        }
        guard !lineInfos.isEmpty else { return 0 }

        func locateRange(of segText: String, segRect: CGRect, in info: LineInfo) -> NSRange? {
            let nsLine = info.fullText as NSString
            guard nsLine.length > 0 else { return nil }
            let measureAttr = info.fullAttr.length == nsLine.length
                ? info.fullAttr
                : NSAttributedString(string: info.fullText, attributes: [.font: origFont])
            let measureLine = CTLineCreateWithAttributedString(measureAttr)
            let targetOffsetX = segRect.minX - info.fullRect.minX

            func pickBest(_ ranges: [NSRange]) -> NSRange {
                if ranges.count == 1 { return ranges[0] }
                return ranges.min(by: { lhs, rhs in
                    let lx = CTLineGetOffsetForStringIndex(measureLine, lhs.location, nil)
                    let rx = CTLineGetOffsetForStringIndex(measureLine, rhs.location, nil)
                    return abs(lx - targetOffsetX) < abs(rx - targetOffsetX)
                }) ?? ranges[0]
            }

            // Tier 1: 精确子串匹配
            let queries = [segText, segText.trimmingCharacters(in: .whitespaces)]
            var candidateRanges: [NSRange] = []
            for q in queries where !q.isEmpty {
                var searchStart = 0
                while searchStart <= nsLine.length {
                    let r = nsLine.range(of: q, options: [], range: NSRange(location: searchStart, length: nsLine.length - searchStart))
                    if r.location == NSNotFound { break }
                    candidateRanges.append(r)
                    searchStart = r.location + max(1, r.length)
                }
                if !candidateRanges.isEmpty { return pickBest(candidateRanges) }
            }

            // Tier 2: 忽略空白字符差异的归一化匹配（兼容 PDFKit 在中文标点周围合成空格不一致）
            var strippedUnits: [unichar] = []
            var unitToOrigIdx: [Int] = []
            for i in 0..<nsLine.length {
                let u = nsLine.character(at: i)
                if u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D || u == 0xA0 { continue }
                strippedUnits.append(u)
                unitToOrigIdx.append(i)
            }
            let nsSeg = segText as NSString
            var segUnits: [unichar] = []
            for i in 0..<nsSeg.length {
                let u = nsSeg.character(at: i)
                if u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D || u == 0xA0 { continue }
                segUnits.append(u)
            }
            if !segUnits.isEmpty && !strippedUnits.isEmpty {
                let strippedFull = NSString(characters: strippedUnits, length: strippedUnits.count)
                let strippedSeg = String(utf16CodeUnits: segUnits, count: segUnits.count)
                var normCandidates: [NSRange] = []
                var start = 0
                while start <= strippedFull.length {
                    let r = strippedFull.range(of: strippedSeg, options: [], range: NSRange(location: start, length: strippedFull.length - start))
                    if r.location == NSNotFound { break }
                    let origStart = unitToOrigIdx[r.location]
                    let origEnd = unitToOrigIdx[r.location + r.length - 1] + 1
                    normCandidates.append(NSRange(location: origStart, length: origEnd - origStart))
                    start = r.location + max(1, r.length)
                }
                if !normCandidates.isEmpty { return pickBest(normCandidates) }
            }

            // Tier 3: 几何坐标兜底（按选区左右边界反推字符索引，确保绝不静默失效）
            let startIdx = max(0, min(nsLine.length, CTLineGetStringIndexForPosition(measureLine, CGPoint(x: max(0, segRect.minX - info.fullRect.minX), y: 0))))
            let endIdx = max(startIdx, min(nsLine.length, CTLineGetStringIndexForPosition(measureLine, CGPoint(x: max(0, segRect.maxX - info.fullRect.minX), y: 0))))
            guard endIdx > startIdx else { return nil }
            return NSRange(location: startIdx, length: endIdx - startIdx)
        }

        let firstInfo = lineInfos[0]
        let lastInfo = lineInfos[lineInfos.count - 1]
        guard let firstRange = locateRange(of: firstInfo.segText, segRect: firstInfo.segRect, in: firstInfo),
              let lastRange = locateRange(of: lastInfo.segText, segRect: lastInfo.segRect, in: lastInfo) else {
            return 0
        }

        willModify("编辑文本")

        let origAttrs: [NSAttributedString.Key: Any] = [.font: origFont, .foregroundColor: origColor]
        let newAttrs: [NSAttributedString.Key: Any] = [.font: finalFont, .foregroundColor: finalColor]

        // 2. 提取首行未选中的前缀与末行未选中的后缀，保留各自原有富文本样式
        let firstNS = firstInfo.fullText as NSString
        let prefixText = firstNS.substring(to: firstRange.location)
        let prefixAttr: NSAttributedString
        if prefixText.isEmpty {
            prefixAttr = NSAttributedString()
        } else if firstRange.location <= firstInfo.fullAttr.length {
            prefixAttr = firstInfo.fullAttr.attributedSubstring(from: NSRange(location: 0, length: firstRange.location))
        } else {
            prefixAttr = NSAttributedString(string: prefixText, attributes: origAttrs)
        }

        let lastNS = lastInfo.fullText as NSString
        let suffixStart = lastRange.location + lastRange.length
        let suffixText = suffixStart <= lastNS.length ? lastNS.substring(from: suffixStart) : ""
        let suffixAttr: NSAttributedString
        if suffixText.isEmpty {
            suffixAttr = NSAttributedString()
        } else if suffixStart < lastInfo.fullAttr.length {
            suffixAttr = lastInfo.fullAttr.attributedSubstring(from: NSRange(location: suffixStart, length: lastInfo.fullAttr.length - suffixStart))
        } else {
            suffixAttr = NSAttributedString(string: suffixText, attributes: origAttrs)
        }

        // 3. 将新文本按行拆分并映射到目标行矩形（支持保持行数、合并为更少行/单行、或新增换行）
        let normalizedNewText = newText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let newLines = normalizedNewText.components(separatedBy: "\n")
        let origLineCount = lineInfos.count
        let pitch: CGFloat
        if origLineCount >= 2 {
            let avgStep = (lineInfos[0].fullRect.midY - lineInfos[origLineCount - 1].fullRect.midY) / CGFloat(origLineCount - 1)
            pitch = max(firstInfo.fullRect.height * 1.15, avgStep)
        } else {
            pitch = max(firstInfo.fullRect.height * 1.35, fontSize * 1.4)
        }

        var targetLines: [(rect: CGRect, attr: NSAttributedString?)] = []
        for idx in 0..<newLines.count {
            let targetRect: CGRect
            if idx < origLineCount {
                targetRect = lineInfos[idx].fullRect
            } else {
                let extra = CGFloat(idx - (origLineCount - 1))
                let base = lineInfos[origLineCount - 1].fullRect
                targetRect = CGRect(x: base.minX, y: base.minY - extra * pitch, width: base.width, height: base.height)
            }
            let attrLine = NSMutableAttributedString()
            if idx == 0 && prefixAttr.length > 0 {
                attrLine.append(prefixAttr)
            }
            if !newLines[idx].isEmpty {
                attrLine.append(NSAttributedString(string: newLines[idx], attributes: newAttrs))
            }
            if idx == newLines.count - 1 && suffixAttr.length > 0 {
                attrLine.append(suffixAttr)
            }
            targetLines.append((targetRect, attrLine.length > 0 ? attrLine : nil))
        }
        if newLines.count < origLineCount {
            for idx in newLines.count..<origLineCount {
                targetLines.append((lineInfos[idx].fullRect, nil))
            }
        }
        let lineDelta = origLineCount - newLines.count
        let shiftY = CGFloat(lineDelta) * pitch
        let origEditedRects = lineInfos.map(\.fullRect)
        let lowestEditedMinY = origEditedRects.map(\.minY).min() ?? 0
        let coveredRects = targetLines.map(\.rect)
        let pageIndex = document.index(for: page)

        // 4. 仅重建被编辑的单个页面，并在栅格化前暂存该页的水印与交互批注，未编辑页面零损拷贝
        var pageBounds = page.bounds(for: .mediaBox)
        let singlePageData = NSMutableData()
        guard let consumer = CGDataConsumer(data: singlePageData as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &pageBounds, nil) else { return 0 }
        let boxData = NSData(bytes: &pageBounds, length: MemoryLayout<CGRect>.size)
        let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
        context.beginPDFPage(pageInfo)

        func drawAttributedCTLine(_ attr: NSAttributedString, in targetRect: CGRect, invisible: Bool) {
            let ctLine = CTLineCreateWithAttributedString(attr)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)
            let baselineY = targetRect.midY - (ascent - descent) / 2.0

            context.saveGState()
            context.setTextDrawingMode(invisible ? .invisible : .fill)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: targetRect.minX, y: baselineY)
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }

        // 提取整页所有未编辑行，并在行数增减时对下方文本行执行垂直重排（消除大空白或避免新行压住下方行）
        struct PageLineItem {
            let rect: CGRect
            let attr: NSAttributedString
        }

        let allNonEdited: [PageLineItem] = (
            page.selection(for: pageBounds)?.selectionsByLine() ?? []
        ).compactMap { ls in
            let raw = (ls.string ?? "").trimmingCharacters(in: .newlines)
            guard !raw.isEmpty else { return nil }
            let r = ls.bounds(for: page)
            guard r.width > 1, r.height > 1 else { return nil }
            let overlapsOrig = origEditedRects.contains { editedRect in
                let overlap = r.intersection(editedRect)
                return !overlap.isNull && overlap.height > min(r.height, editedRect.height) * 0.45
            }
            if overlapsOrig { return nil }
            let (detectedFont, detectedColor) = detectedTextStyle(for: ls, fallbackSize: max(8, r.height * 0.82))
            let rawAttr = normalizedAttributedString(from: ls.attributedString, fallbackFont: detectedFont, fallbackColor: detectedColor)
            let trimmedAttr = Self.trimmingNewlines(from: rawAttr)
            let finalAttr = trimmedAttr.length > 0
                ? trimmedAttr
                : NSAttributedString(string: raw, attributes: [.font: detectedFont, .foregroundColor: detectedColor])
            return PageLineItem(rect: r, attr: finalAttr)
        }

        let candidateBelow = allNonEdited.filter { $0.rect.midY < lowestEditedMinY }
        let canReflow: Bool
        if lineDelta == 0 || candidateBelow.isEmpty {
            canReflow = false
        } else if shiftY < 0 {
            let minBelowY = candidateBelow.map(\.rect.minY).min() ?? pageBounds.minY
            canReflow = (minBelowY + shiftY) >= pageBounds.minY + 8
        } else {
            canReflow = true
        }

        let reflowedBelow: [PageLineItem] = canReflow ? candidateBelow : []
        let staticLines: [PageLineItem] = allNonEdited.filter { item in
            if canReflow && item.rect.midY < lowestEditedMinY { return false }
            if !canReflow {
                let overlapsCovered = coveredRects.contains { editedRect in
                    let overlap = item.rect.intersection(editedRect)
                    return !overlap.isNull && overlap.height > min(item.rect.height, editedRect.height) * 0.45
                }
                if overlapsCovered { return false }
            }
            return true
        }

        // 暂存当前页上的水印与用户交互标注，防止栅格化时烧死
        let preservedAnnots = page.annotations.filter {
            $0.type != "Widget" && $0.type != "Link" && $0.type != "Popup"
        }
        for a in preservedAnnots { page.removeAnnotation(a) }

        // 先在底层绘制无需移动的未编辑行文本层
        for item in staticLines {
            drawAttributedCTLine(item.attr, in: item.rect, invisible: false)
        }

        // 在文本层上方绘制高清 3x 不透明视觉基底，同时采样每行四周真实底色（避免彩色横幅/灰底卡片被挖白洞）
        let renderedBase = OCRService.shared.renderPageToCGImage(page, scale: 3.0)
        if let cgImage = renderedBase {
            context.draw(cgImage, in: pageBounds)
        } else {
            page.draw(with: .mediaBox, to: context)
        }
        for a in preservedAnnots { page.addAnnotation(a) }

        // 第一遍：统一用采样到的真实背景色擦除所有编辑行与待重排下方行的原位置
        let rectsToErase = targetLines.map(\.rect) + reflowedBelow.map(\.rect)
        for rect in rectsToErase {
            let sampledBG = renderedBase.flatMap { Self.sampleBackgroundColor(in: $0, around: rect, pageBounds: pageBounds) } ?? .white
            context.saveGState()
            context.setFillColor(sampledBG.cgColor)
            context.fill(CGRect(x: rect.minX - 1, y: rect.minY - 1,
                                width: rect.width + 2, height: rect.height + 2))
            context.restoreGState()
        }

        // 第二遍：逐行重绘编辑后的富文本与垂直重排后的下方文本行
        for item in targetLines {
            if let attrLine = item.attr {
                drawAttributedCTLine(attrLine, in: item.rect, invisible: false)
            }
        }
        for item in reflowedBelow {
            let shiftedRect = item.rect.offsetBy(dx: 0, dy: shiftY)
            drawAttributedCTLine(item.attr, in: shiftedRect, invisible: false)
        }
        context.endPDFPage()
        context.closePDF()

        guard let rebuiltPage = PDFDocument(data: singlePageData as Data)?.page(at: 0) else { return 0 }
        rebuiltPage.rotation = page.rotation
        for a in preservedAnnots { rebuiltPage.addAnnotation(a) }

        let rewritten = PDFDocument()
        for i in 0..<document.pageCount {
            if i == pageIndex {
                rewritten.insert(rebuiltPage, at: rewritten.pageCount)
            } else if let p = document.page(at: i) {
                if let pData = p.dataRepresentation, let copy = PDFDocument(data: pData)?.page(at: 0) {
                    rewritten.insert(copy, at: rewritten.pageCount)
                } else {
                    rewritten.insert(p, at: rewritten.pageCount)
                }
            }
        }
        guard rewritten.pageCount == document.pageCount else { return 0 }
        DocumentOperations.shared.preserveMetadataAndOutlines(from: document, to: rewritten)
        NotificationCenter.default.post(name: .documentDidReplace, object: rewritten)
        return lineInfos.count
    }

    private static func trimmingNewlines(from attr: NSAttributedString) -> NSAttributedString {
        guard attr.length > 0 else { return attr }
        let ns = attr.string as NSString
        var start = 0
        var end = ns.length
        while start < end {
            let ch = ns.character(at: start)
            if ch == 10 || ch == 13 { start += 1 } else { break }
        }
        while end > start {
            let ch = ns.character(at: end - 1)
            if ch == 10 || ch == 13 { end -= 1 } else { break }
        }
        guard start < end else { return NSAttributedString() }
        return attr.attributedSubstring(from: NSRange(location: start, length: end - start))
    }

    /// 从渲染底图中采样指定文字行四周紧邻像素的中位数 RGB 作为真实背景色
    static func sampleBackgroundColor(in cgImage: CGImage, around rect: CGRect, pageBounds: CGRect) -> NSColor? {
        guard let data = cgImage.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return nil }
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0, pageBounds.width > 0, pageBounds.height > 0 else { return nil }
        let scaleX = CGFloat(w) / pageBounds.width
        let scaleY = CGFloat(h) / pageBounds.height
        let bpr = cgImage.bytesPerRow
        let bpp = cgImage.bitsPerPixel / 8
        guard bpp >= 3 else { return nil }

        let xMin = Int(((rect.minX - pageBounds.minX) * scaleX).rounded())
        let xMax = Int(((rect.maxX - pageBounds.minX) * scaleX).rounded())
        let yTop = h - 1 - Int(((rect.maxY - pageBounds.minY) * scaleY).rounded())
        let yBot = h - 1 - Int(((rect.minY - pageBounds.minY) * scaleY).rounded())

        var rs: [UInt8] = [], gs: [UInt8] = [], bs: [UInt8] = []
        let pad = max(2, Int(scaleX * 2))

        func sample(_ x: Int, _ y: Int) {
            guard x >= 0, x < w, y >= 0, y < h else { return }
            let off = y * bpr + x * bpp
            rs.append(ptr[off]); gs.append(ptr[off + 1]); bs.append(ptr[off + 2])
        }

        let step = max(1, (xMax - xMin) / 16)
        for x in stride(from: xMin, through: xMax, by: step) {
            sample(x, yTop - pad)
            sample(x, yBot + pad)
        }
        let midY = (yTop + yBot) / 2
        sample(xMin - pad, midY)
        sample(xMax + pad, midY)

        guard !rs.isEmpty else { return nil }
        rs.sort(); gs.sort(); bs.sort()
        let m = rs.count / 2
        return NSColor(srgbRed: CGFloat(rs[m]) / 255.0,
                       green: CGFloat(gs[m]) / 255.0,
                       blue: CGFloat(bs[m]) / 255.0,
                       alpha: 1.0)
    }

    /// 供编辑弹窗预填：精确检测当前选区的真实字体、字号和颜色（直接读取 selection.attributedString，杜绝同页重复词误判）
    func detectedTextStyle(for selection: PDFSelection, fallbackSize: CGFloat? = nil) -> (font: NSFont, color: NSColor) {
        let fbSize = fallbackSize ?? fontSize
        let defaultSans = NSFont(name: "PingFangSC-Regular", size: fbSize) ?? NSFont.systemFont(ofSize: fbSize)
        if let selAttr = selection.attributedString, selAttr.length > 0 {
            let text = selAttr.string
            var idx = 0
            for (i, ch) in text.enumerated() where !ch.isWhitespace && !ch.isNewline {
                idx = i
                break
            }
            let safeIdx = min(idx, selAttr.length - 1)
            let attrs = selAttr.attributes(at: safeIdx, effectiveRange: nil)
            let rawFont = attrs[.font] as? NSFont ?? defaultSans
            let rawColor = attrs[.foregroundColor] as? NSColor ?? .black
            return (normalizePDFExtractedFont(rawFont, sampleText: text, fallbackSize: fbSize),
                    rawColor.usingColorSpace(.sRGB) ?? rawColor)
        }
        guard let page = selection.pages.first, let text = selection.string, !text.isEmpty else {
            return (defaultSans, .black)
        }
        return textStyle(for: text, on: page, fallbackSize: fbSize)
    }

    private func normalizedAttributedString(from attr: NSAttributedString?,
                                            fallbackFont: NSFont,
                                            fallbackColor: NSColor) -> NSAttributedString {
        guard let attr, attr.length > 0 else { return NSAttributedString() }
        let out = NSMutableAttributedString(attributedString: attr)
        let fullRange = NSRange(location: 0, length: out.length)
        out.enumerateAttributes(in: fullRange, options: []) { attrs, subRange, _ in
            let subStr = (out.string as NSString).substring(with: subRange)
            let rawFont = attrs[.font] as? NSFont ?? fallbackFont
            let rawColor = attrs[.foregroundColor] as? NSColor ?? fallbackColor
            let normFont = normalizePDFExtractedFont(rawFont, sampleText: subStr, fallbackSize: fallbackFont.pointSize)
            let normColor = rawColor.usingColorSpace(.sRGB) ?? rawColor
            out.setAttributes([.font: normFont, .foregroundColor: normColor], range: subRange)
        }
        return out
    }

    /// 从页面属性字符串中提取指定文字的字体和颜色（兜底方法）
    private func textStyle(for text: String, on page: PDFPage, fallbackSize: CGFloat) -> (NSFont, NSColor) {
        let defaultSans = NSFont(name: "PingFangSC-Regular", size: fallbackSize) ?? NSFont.systemFont(ofSize: fallbackSize)
        let fallback = (defaultSans, NSColor.black)
        guard let attr = page.attributedString else { return fallback }
        let range = (attr.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return fallback }
        var effective = NSRange()
        let attrs = attr.attributes(at: range.location, effectiveRange: &effective)
        let rawFont = attrs[.font] as? NSFont ?? fallback.0
        let rawColor = attrs[.foregroundColor] as? NSColor ?? fallback.1
        let normalizedFont = normalizePDFExtractedFont(rawFont, sampleText: text, fallbackSize: fallbackSize)
        let normalizedColor = rawColor.usingColorSpace(.sRGB) ?? rawColor
        return (normalizedFont, normalizedColor)
    }

    /// 修正 PDFKit 提取系统字体（.SFNS / .PingFangUI）时被 CoreText 静默回退为 TimesNewRomanPSMT 导致中文变宋体的问题
    private func normalizePDFExtractedFont(_ font: NSFont, sampleText: String, fallbackSize: CGFloat? = nil) -> NSFont {
        let name = font.fontName
        let size = font.pointSize > 0 ? font.pointSize : (fallbackSize ?? fontSize)
        let isBold = font.fontDescriptor.symbolicTraits.contains(.bold)
            || name.localizedCaseInsensitiveContains("Bold")
            || name.localizedCaseInsensitiveContains("Semibold")
            || name.localizedCaseInsensitiveContains("Medium")

        let hasCJK = sampleText.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3000...0x303F).contains(scalar.value)
        }
        let isSystemFallback = name.hasPrefix(".") || (name == "TimesNewRomanPSMT" && hasCJK)
        if isSystemFallback {
            let targetName = isBold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
            return NSFont(name: targetName, size: size) ?? NSFont.systemFont(ofSize: size, weight: isBold ? .semibold : .regular)
        }
        return font
    }

    // MARK: - 导出修复（支持混合页面尺寸 + 自定义图章/图片/自由文本完整渲染，且保留可移除水印）

    /// 当文档包含需要自定义渲染的标注（Image/Stamp/FreeText）时，按每页真实 mediaBox 导出，并保留可移除水印标注
    func exportReadyDocument(_ document: PDFDocument) -> PDFDocument {
        let needsFlatten = (0..<document.pageCount).contains { idx in
            guard let page = document.page(at: idx) else { return false }
            return page.annotations.contains { annot in
                annot is ImagePDFAnnotation || annot is StampPDFAnnotation ||
                (annot.type == "FreeText" && !(annot.contents ?? "").isEmpty)
            }
        }
        if !needsFlatten { return document }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return document }
        var defaultBox = document.page(at: 0)?.bounds(for: .mediaBox)
            ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else { return document }

        var savedWatermarksByPage: [Int: [PDFAnnotation]] = [:]

        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            var pageBox = page.bounds(for: .mediaBox)
            let boxData = NSData(bytes: &pageBox, length: MemoryLayout<CGRect>.size)
            let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
            context.beginPDFPage(pageInfo)

            let customFreeTexts = page.annotations.filter {
                $0.type == "FreeText" && !($0.contents ?? "").isEmpty
            }
            let watermarks = page.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }
            if !watermarks.isEmpty { savedWatermarksByPage[i] = watermarks }

            for ft in customFreeTexts { page.removeAnnotation(ft) }
            for wm in watermarks { page.removeAnnotation(wm) }

            page.draw(with: .mediaBox, to: context)

            // 恢复内存中当前文档上的标注
            for ft in customFreeTexts { page.addAnnotation(ft) }
            for wm in watermarks { page.addAnnotation(wm) }

            if !customFreeTexts.isEmpty {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                for annot in customFreeTexts {
                    let rect = annot.bounds
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: annot.font ?? NSFont.systemFont(ofSize: fontSize),
                        .foregroundColor: annot.fontColor ?? NSColor.black
                    ]
                    (annot.contents! as NSString).draw(in: rect, withAttributes: attrs)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
            context.endPDFPage()
        }
        context.closePDF()
        guard let exported = PDFDocument(data: data as Data) else { return document }
        for (pageIdx, wms) in savedWatermarksByPage {
            if let outPage = exported.page(at: pageIdx) {
                for wm in wms { outPage.addAnnotation(wm) }
            }
        }
        DocumentOperations.shared.preserveMetadataAndOutlines(from: document, to: exported)
        return exported
    }

    // MARK: - 删除 / 查找

    func remove(_ annot: PDFAnnotation, from page: PDFPage) {
        willModify("删除标注")
        page.removeAnnotation(annot)
        notifyChange()
    }

    /// 查找位于页面坐标 point 处的可编辑文本/便签标注（供双击编辑）
    func editableAnnotation(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        for annot in page.annotations.reversed() {
            guard annot.type == "FreeText" || annot.type == "Text" else { continue }
            if annot.bounds.insetBy(dx: -4, dy: -4).contains(point) { return annot }
        }
        return nil
    }

    func clearAnnotations(on page: PDFPage) {
        let removable = page.annotations.filter {
            $0.type != "Widget" && $0.type != "Link" && $0.type != "Popup"
                && !DocumentOperations.isWatermarkAnnotation($0)
        }
        guard !removable.isEmpty else { return }
        willModify("清空页面标注")
        for annot in removable {
            page.removeAnnotation(annot)
        }
        notifyChange()
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .annotationDidChange, object: nil)
    }

    private func willModify(_ label: String) {
        NotificationCenter.default.post(
            name: .documentWillChange, object: nil, userInfo: ["label": label]
        )
    }
}
