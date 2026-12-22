import AppKit
import PDFKit

/// Mock PDF 与测试资源工厂：用于构造各类复杂真实场景的 PDF 文档
enum MockPDFFactory {

    /// 生成多页、可自定义每页文本与页面尺寸（支持混合 A4 纵向 / 横向）的 PDF
    static func makeTextPDF(pages: [(text: String, size: CGSize)]) -> PDFDocument {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        var defaultBox = pages.first.map { CGRect(origin: .zero, size: $0.size) }
            ?? CGRect(x: 0, y: 0, width: 595, height: 842)
        let ctx = CGContext(consumer: consumer, mediaBox: &defaultBox, nil)!

        for spec in pages {
            var box = CGRect(origin: .zero, size: spec.size)
            let boxData = NSData(bytes: &box, length: MemoryLayout<CGRect>.size)
            let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
            ctx.beginPDFPage(pageInfo)

            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(box)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let font = NSFont(name: "PingFangSC-Regular", size: 16)
                ?? NSFont(name: "Helvetica", size: 16)
                ?? NSFont.systemFont(ofSize: 16)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            let lines = spec.text.components(separatedBy: "\n")
            var y = spec.size.height - 72
            for line in lines {
                (line as NSString).draw(at: NSPoint(x: 56, y: y), withAttributes: attrs)
                y -= 28
            }
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return PDFDocument(data: data as Data)!
    }

    /// 生成包含多级书签大纲的 3 页 PDF
    static func makeOutlinedPDF() -> PDFDocument {
        let doc = makeTextPDF(pages: [
            ("Chapter 1 Introduction\nPDF Studio Overview", CGSize(width: 595, height: 842)),
            ("Chapter 2 Architecture\nCore Engine Details", CGSize(width: 595, height: 842)),
            ("Chapter 3 Verification\nMock Acceptance Suite", CGSize(width: 595, height: 842))
        ])
        let root = PDFOutline()
        for i in 0..<doc.pageCount {
            let child = PDFOutline()
            child.label = "第 \(i + 1) 章"
            if let page = doc.page(at: i) {
                child.destination = PDFDestination(page: page, at: NSPoint(x: 0, y: 800))
            }
            root.insertChild(child, at: i)
        }
        doc.outlineRoot = root
        return doc
    }

    /// 生成纯图片扫描件风格 PDF（零 PDF 文本层，专用于验证 Vision OCR 端到端识别）
    static func makeScannedImagePDF(lines: [String], size: CGSize = CGSize(width: 600, height: 400)) -> PDFDocument {
        let scale: CGFloat = 2.0
        let w = Int(size.width * scale)
        let h = Int(size.height * scale)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bmpCtx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        bmpCtx.setFillColor(NSColor.white.cgColor)
        bmpCtx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        bmpCtx.scaleBy(x: scale, y: scale)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bmpCtx, flipped: false)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 28),
            .foregroundColor: NSColor.black
        ]
        var y = size.height - 90
        for line in lines {
            (line as NSString).draw(at: NSPoint(x: 48, y: y), withAttributes: attrs)
            y -= 56
        }
        NSGraphicsContext.restoreGraphicsState()

        let cgImage = bmpCtx.makeImage()!

        let pdfData = NSMutableData()
        let consumer = CGDataConsumer(data: pdfData as CFMutableData)!
        var box = CGRect(origin: .zero, size: size)
        let pdfCtx = CGContext(consumer: consumer, mediaBox: &box, nil)!
        pdfCtx.beginPDFPage(nil)
        pdfCtx.draw(cgImage, in: box)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()

        return PDFDocument(data: pdfData as Data)!
    }

    /// 生成含表单域 (Widget) 的 PDF，用于验证清页/橡皮擦不会误删表单控件
    static func makeFormWidgetPDF() -> PDFDocument {
        let doc = makeTextPDF(pages: [
            ("Form Application\nName Field Below", CGSize(width: 595, height: 842))
        ])
        if let page = doc.page(at: 0) {
            let widget = PDFAnnotation(bounds: CGRect(x: 60, y: 650, width: 220, height: 28),
                                       forType: .widget, withProperties: nil)
            widget.widgetFieldType = .text
            widget.fieldName = "applicant_name"
            widget.widgetStringValue = "Alice"
            page.addAnnotation(widget)
        }
        return doc
    }

    /// 生成 Mock 手写签名透明图片
    static func makeSignatureImage(size: CGSize = CGSize(width: 200, height: 80)) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.black.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 3.0
        path.move(to: NSPoint(x: 20, y: 20))
        path.curve(to: NSPoint(x: 170, y: 55),
                   controlPoint1: NSPoint(x: 60, y: 75),
                   controlPoint2: NSPoint(x: 120, y: 5))
        path.stroke()
        img.unlockFocus()
        return img
    }

    /// 生成损坏的无效 PDF 字节流
    static func makeCorruptedPDFData() -> Data {
        return Data("NOT_A_VALID_PDF_FILE_0xDEADBEEF".utf8)
    }
}
