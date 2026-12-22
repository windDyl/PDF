import AppKit
import PDFKit

/// PDF Studio 2.0 全面 Mock 功能验证与验收测试入口
@main
struct AcceptanceTestsMain {
    static func main() {
        // 初始化无界面 AppKit 环境，确保 NSFont / NSGraphicsContext / NSView / PDFView 可正常工作
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let t = TestHarness.shared
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFStudioAcceptance_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // ============================================================
        // Suite 1: 文档读取、混合页面尺寸与容错
        // ============================================================
        t.suite("1. 文档读取与容错验证") {
            t.test("读取多页混合尺寸 Mock PDF (A4 纵向 + 横向)") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("第一页 A4 纵向内容\nHello PDF Studio", CGSize(width: 595, height: 842)),
                    ("第二页 横向宽屏内容\nLandscape Page", CGSize(width: 842, height: 595))
                ])
                t.expectEqual(doc.pageCount, 2)
                t.expectApprox(doc.page(at: 0)!.bounds(for: .mediaBox).width, 595)
                t.expectApprox(doc.page(at: 1)!.bounds(for: .mediaBox).width, 842)
                t.expect((doc.page(at: 0)?.string ?? "").contains("Hello PDF Studio"))
            }

            t.test("损坏 PDF 字节流安全返回 nil 不崩溃") {
                let bad = PDFDocument(data: MockPDFFactory.makeCorruptedPDFData())
                t.expect(bad == nil, "损坏数据不应构造有效 PDFDocument")
            }
        }

        // ============================================================
        // Suite 2: 标注引擎全量测试
        // ============================================================
        t.suite("2. 标注引擎全量测试 (AnnotationManager)") {
            t.test("文本标记：高亮、下划线、删除线") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Swift PDFKit Highlight Test\nUnderline Target Line\nStrikeOut Target Line", CGSize(width: 595, height: 842))
                ])
                let page = doc.page(at: 0)!
                let hlSel = doc.findString("Highlight", withOptions: []).first!
                let ulSel = doc.findString("Underline", withOptions: []).first!
                let soSel = doc.findString("StrikeOut", withOptions: []).first!

                t.expectEqual(AnnotationManager.shared.addTextMarkup(.highlight, selection: hlSel, color: .systemYellow), 1)
                t.expectEqual(AnnotationManager.shared.addTextMarkup(.underline, selection: ulSel, color: .systemBlue), 1)
                t.expectEqual(AnnotationManager.shared.addTextMarkup(.strikeOut, selection: soSel, color: .systemRed), 1)

                let types = Set(page.annotations.compactMap { $0.type })
                t.expect(types.contains("Highlight"))
                t.expect(types.contains("Underline"))
                t.expect(types.contains("StrikeOut"))
            }

            t.test("自由画笔 Ink 与单点防呆") {
                let doc = MockPDFFactory.makeTextPDF(pages: [("Ink Canvas", CGSize(width: 595, height: 842))])
                let page = doc.page(at: 0)!
                t.expect(!AnnotationManager.shared.addInk(page: page, points: [CGPoint(x: 10, y: 10)], color: .red, width: 2))
                let ok = AnnotationManager.shared.addInk(
                    page: page,
                    points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 90), CGPoint(x: 140, y: 60)],
                    color: .systemRed, width: 3
                )
                t.expect(ok)
                t.expectEqual(page.annotations.filter { $0.type == "Ink" }.count, 1)
            }

            t.test("直线、箭头、矩形与椭圆标注") {
                let doc = MockPDFFactory.makeTextPDF(pages: [("Shapes", CGSize(width: 595, height: 842))])
                let page = doc.page(at: 0)!

                let line = AnnotationManager.shared.addLine(
                    page: page, start: CGPoint(x: 50, y: 100), end: CGPoint(x: 200, y: 100),
                    color: .systemBlue, width: 2, isArrow: false
                )
                let arrow = AnnotationManager.shared.addLine(
                    page: page, start: CGPoint(x: 50, y: 150), end: CGPoint(x: 200, y: 220),
                    color: .systemRed, width: 3, isArrow: true
                )
                t.expectNotNil(line)
                t.expectNotNil(arrow)
                t.expectEqual(line?.endLineStyle, PDFLineStyle.none)
                t.expectEqual(arrow?.endLineStyle, PDFLineStyle.closedArrow)

                // 过短线段防呆
                let tiny = AnnotationManager.shared.addLine(
                    page: page, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 11, y: 11),
                    color: .black, width: 1, isArrow: false
                )
                t.expect(tiny == nil)

                t.expect(AnnotationManager.shared.addShape(page: page, rect: CGRect(x: 60, y: 300, width: 120, height: 80), tool: .square, color: .systemGreen))
                t.expect(AnnotationManager.shared.addShape(page: page, rect: CGRect(x: 220, y: 300, width: 100, height: 100), tool: .circle, color: .systemOrange))
                t.expect(!AnnotationManager.shared.addShape(page: page, rect: CGRect(x: 0, y: 0, width: 1, height: 1), tool: .square, color: .black))
                t.expectEqual(page.annotations.count, 4)
            }

            t.test("便签、自由文本、图章与手写签名/图片标注") {
                let doc = MockPDFFactory.makeTextPDF(pages: [("Review", CGSize(width: 595, height: 842))])
                let page = doc.page(at: 0)!

                let note = AnnotationManager.shared.addNote(page: page, at: CGPoint(x: 100, y: 500), color: .systemYellow, text: "此处需复核")
                let ft = AnnotationManager.shared.addFreeText(page: page, rect: CGRect(x: 120, y: 400, width: 200, height: 40), text: "补充说明", color: .systemBlue, size: 16)
                let stamp = AnnotationManager.shared.addStamp(page: page, at: CGPoint(x: 300, y: 600), text: StampPreset.approved.rawValue, color: StampPreset.approved.color)
                let sig = AnnotationManager.shared.addImageAnnotation(page: page, rect: CGRect(x: 320, y: 200, width: 160, height: 64), image: MockPDFFactory.makeSignatureImage(), label: "手写签名")

                t.expectEqual(note.contents, "此处需复核")
                t.expectEqual(ft.contents, "补充说明")
                t.expectEqual(ft.font?.pointSize, 16)
                t.expect(stamp is StampPDFAnnotation)
                t.expect(sig is ImagePDFAnnotation)
                let userAnnots = page.annotations.filter { $0.type != "Popup" }
                t.expectEqual(userAnnots.count, 4)
            }
        }

        // ============================================================
        // Suite 3: 橡皮擦、拖拽移动与表单 Widget 保护
        // ============================================================
        t.suite("3. 橡皮擦、拖拽移动与表单保护") {
            t.test("命中检测、拖拽移动标注与橡皮擦精准擦除") {
                let doc = MockPDFFactory.makeFormWidgetPDF()
                let page = doc.page(at: 0)!
                let initialWidgets = page.annotations.filter { $0.type == "Widget" }.count
                t.expectEqual(initialWidgets, 1)

                let note = AnnotationManager.shared.addNote(page: page, at: CGPoint(x: 200, y: 300), color: .yellow, text: "可移动便签")
                let origOrigin = note.bounds.origin

                let hit = AnnotationManager.shared.hitTestAnnotation(at: CGPoint(x: 200, y: 300), on: page)
                t.expect(hit === note, "应精准命中便签")

                // 移动便签
                AnnotationManager.shared.moveAnnotation(note, by: CGPoint(x: 45, y: -30), on: page)
                t.expectApprox(note.bounds.origin.x, origOrigin.x + 45)
                t.expectApprox(note.bounds.origin.y, origOrigin.y - 30)

                // 橡皮擦尝试擦除表单 Widget 位置 -> 必须受保护不可擦除
                let erasedWidget = AnnotationManager.shared.eraseAnnotation(at: CGPoint(x: 100, y: 660), on: page)
                t.expect(!erasedWidget, "橡皮擦不能误删表单 Widget")

                // 橡皮擦擦除移动后的便签 -> 成功
                let erasedNote = AnnotationManager.shared.eraseAnnotation(at: CGPoint(x: 245, y: 270), on: page)
                t.expect(erasedNote, "橡皮擦应成功擦除目标便签")
                t.expectEqual(page.annotations.filter { $0.type == "Widget" }.count, 1)
            }

            t.test("清空页面标注保留表单 Widget") {
                let doc = MockPDFFactory.makeFormWidgetPDF()
                let page = doc.page(at: 0)!
                _ = AnnotationManager.shared.addShape(page: page, rect: CGRect(x: 50, y: 100, width: 80, height: 60), tool: .square, color: .red)
                _ = AnnotationManager.shared.addStamp(page: page, at: CGPoint(x: 200, y: 200), text: "草稿", color: .gray)
                t.expectEqual(page.annotations.count, 3)

                AnnotationManager.shared.clearAnnotations(on: page)
                t.expectEqual(page.annotations.count, 1, "清页后应仅保留 Widget")
                t.expectEqual(page.annotations.first?.type, "Widget")
            }
        }

        // ============================================================
        // Suite 4: 选中文本替换与永久密文涂黑
        // ============================================================
        t.suite("4. 文本编辑替换与永久密文涂黑") {
            t.test("选中文本替换后新文本可检索且多页尺寸保持不变") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Contract Version 1.0 Draft\nAuthor: Bob", CGSize(width: 595, height: 842)),
                    ("Appendix Landscape Table", CGSize(width: 842, height: 595))
                ])
                var replacedDoc: PDFDocument?
                let token = NotificationCenter.default.addObserver(forName: .documentDidReplace, object: nil, queue: nil) { note in
                    replacedDoc = note.object as? PDFDocument
                }
                defer { NotificationCenter.default.removeObserver(token) }

                let sel = doc.findString("Draft", withOptions: []).first!
                let count = AnnotationManager.shared.replaceSelectedText(
                    in: doc, selection: sel, with: "FINAL", fontSize: 16, textColor: .systemRed
                )
                t.expectEqual(count, 1)
                t.expectNotNil(replacedDoc)
                t.expectEqual(replacedDoc!.pageCount, 2)
                t.expectApprox(replacedDoc!.page(at: 1)!.bounds(for: .mediaBox).width, 842, "第二页横向尺寸不应被第一页覆盖")
                t.expect((replacedDoc!.page(at: 0)?.string ?? "").contains("FINAL"), "替换后的新文本应存在于文本层")
                t.expect((replacedDoc!.page(at: 0)?.string ?? "").contains("Author: Bob"), "未编辑的第 2 行必须仍保留可选中文本层")

                // 连续二次编辑第 2 行，验证不会总是吸回第 1 行
                let sel2 = replacedDoc!.findString("Bob", withOptions: []).first
                t.expectNotNil(sel2, "编辑第 1 行后应仍能选中第 2 行的 Bob")
                let count2 = AnnotationManager.shared.replaceSelectedText(
                    in: replacedDoc!, selection: sel2!, with: "Alice", fontSize: 16, textColor: .black
                )
                t.expectEqual(count2, 1)
                let afterSecond = replacedDoc!.page(at: 0)?.string ?? ""
                t.expect(afterSecond.contains("FINAL"), "第 1 行修改应保留")
                t.expect(afterSecond.contains("Alice"), "第 2 行修改应生效")
                t.expect(!afterSecond.contains("Bob"), "第 2 行旧文字应清除")

                // 连续对同一行编辑 5 次，验证行中心 midY 零漂移（行间距不增大）
                let origMidY = doc.findString("Draft", withOptions: []).first!.bounds(for: doc.page(at: 0)!).midY
                var iterDoc = replacedDoc!
                let tokens = ["FINAL", "REV1", "REV2", "REV3", "REV4", "REV5"]
                for step in 0..<5 {
                    let s = iterDoc.findString(tokens[step], withOptions: []).first!
                    _ = AnnotationManager.shared.replaceSelectedText(
                        in: iterDoc, selection: s, with: tokens[step + 1], fontSize: 16, textColor: .black
                    )
                    iterDoc = replacedDoc!
                }
                let finalMidY = iterDoc.findString("REV5", withOptions: []).first!.bounds(for: iterDoc.page(at: 0)!).midY
                t.expectApprox(finalMidY, origMidY, eps: 0.5, "连续修改 5 次后行垂直位置必须零漂移")
            }

            t.test("永久密文涂黑彻底清除底层敏感文本") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Confidential Record\nSECRET_SSN_998877\nPublic Summary", CGSize(width: 595, height: 842))
                ])
                let page = doc.page(at: 0)!
                let secretSel = doc.findString("SECRET_SSN_998877", withOptions: []).first!
                let rect = secretSel.bounds(for: page).insetBy(dx: -4, dy: -4)

                let redactAnnot = AnnotationManager.shared.addRedaction(page: page, rect: rect)
                t.expectNotNil(redactAnnot)

                let applied = AnnotationManager.shared.applyRedactions(in: doc)
                t.expectEqual(applied.appliedCount, 1)
                let afterText = applied.document.page(at: 0)?.string ?? ""
                t.expect(!afterText.contains("SECRET_SSN_998877"), "应用密文后底层敏感文本必须被彻底销毁")
            }
        }

        // ============================================================
        // Suite 5: 混合尺寸页面导出验证
        // ============================================================
        t.suite("5. 混合尺寸页面导出保真度验证") {
            t.test("包含 FreeText / 图章 / 签名的混合尺寸 PDF 导出不畸变") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Portrait Page", CGSize(width: 595, height: 842)),
                    ("Landscape Page", CGSize(width: 842, height: 595))
                ])
                _ = AnnotationManager.shared.addFreeText(page: doc.page(at: 0)!, rect: CGRect(x: 60, y: 400, width: 180, height: 32), text: "导出文本测试", color: .black, size: 14)
                _ = AnnotationManager.shared.addStamp(page: doc.page(at: 1)!, at: CGPoint(x: 400, y: 300), text: "已审阅", color: .systemBlue)
                _ = AnnotationManager.shared.addImageAnnotation(page: doc.page(at: 1)!, rect: CGRect(x: 500, y: 120, width: 140, height: 56), image: MockPDFFactory.makeSignatureImage(), label: "签名")

                let exported = AnnotationManager.shared.exportReadyDocument(doc)
                t.expectEqual(exported.pageCount, 2)
                t.expectApprox(exported.page(at: 0)!.bounds(for: .mediaBox).width, 595)
                t.expectApprox(exported.page(at: 0)!.bounds(for: .mediaBox).height, 842)
                t.expectApprox(exported.page(at: 1)!.bounds(for: .mediaBox).width, 842)
                t.expectApprox(exported.page(at: 1)!.bounds(for: .mediaBox).height, 595)

                let outURL = tempRoot.appendingPathComponent("mixed_export.pdf")
                t.expect(exported.write(to: outURL))
                let reloaded = PDFDocument(url: outURL)
                t.expectNotNil(reloaded)
                t.expectEqual(reloaded?.pageCount, 2)
            }
        }

        // ============================================================
        // Suite 6: 页面组织全流程
        // ============================================================
        t.suite("6. 页面组织 (增/删/复制/旋转/重排)") {
            t.test("插入空白页、复制页、删除页与单页保护") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Page Alpha", CGSize(width: 595, height: 842))
                ])
                t.expect(!DocumentOperations.shared.deletePage(in: doc, at: 0), "仅剩 1 页时必须阻止删除")
                t.expect(DocumentOperations.shared.insertBlankPage(in: doc, at: 1))
                t.expectEqual(doc.pageCount, 2)
                t.expect(DocumentOperations.shared.duplicatePage(in: doc, at: 0))
                t.expectEqual(doc.pageCount, 3)
                t.expect((doc.page(at: 1)?.string ?? "").contains("Page Alpha"))
                t.expect(DocumentOperations.shared.deletePage(in: doc, at: 2))
                t.expectEqual(doc.pageCount, 2)
            }

            t.test("页面旋转角度归一化与页面顺序交换") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("First Page", CGSize(width: 595, height: 842)),
                    ("Second Page", CGSize(width: 595, height: 842))
                ])
                t.expectEqual(DocumentOperations.shared.rotatePage(in: doc, at: 0, deltaDegrees: 90), 90)
                t.expectEqual(DocumentOperations.shared.rotatePage(in: doc, at: 0, deltaDegrees: -180), 270)
                t.expectEqual(DocumentOperations.shared.rotatePage(in: doc, at: 0, deltaDegrees: 90), 0)

                t.expect(DocumentOperations.shared.movePage(in: doc, from: 0, to: 1))
                t.expect((doc.page(at: 0)?.string ?? "").contains("Second Page"))
                t.expect((doc.page(at: 1)?.string ?? "").contains("First Page"))
            }
        }

        // ============================================================
        // Suite 7: 页码范围解析、提取、合并与拆分
        // ============================================================
        t.suite("7. 页码解析、提取、合并与拆分") {
            t.test("parsePageRange 支持中英文分隔、倒序、去重与越界过滤") {
                let ops = DocumentOperations.shared
                t.expectEqual(ops.parsePageRange("1-3, 5", pageCount: 6), [0, 1, 2, 4])
                t.expectEqual(ops.parsePageRange("4-2，2, 99, 0", pageCount: 5), [1, 2, 3])
                t.expectEqual(ops.parsePageRange("", pageCount: 3), [0, 1, 2])
                t.expectEqual(ops.parsePageRange("abc", pageCount: 3), [])
            }

            t.test("提取子集、合并多文档与按页拆分") {
                let ops = DocumentOperations.shared
                let d1 = MockPDFFactory.makeTextPDF(pages: [
                    ("D1P1", CGSize(width: 595, height: 842)),
                    ("D1P2", CGSize(width: 595, height: 842)),
                    ("D1P3", CGSize(width: 595, height: 842))
                ])
                let d2 = MockPDFFactory.makeTextPDF(pages: [
                    ("D2P1", CGSize(width: 595, height: 842)),
                    ("D2P2", CGSize(width: 595, height: 842))
                ])

                let merged = ops.mergeDocuments([d1, d2])!
                t.expectEqual(merged.pageCount, 5)
                t.expect((merged.page(at: 3)?.string ?? "").contains("D2P1"))

                let extracted = ops.extractPages(from: merged, indices: [0, 2, 4])!
                t.expectEqual(extracted.pageCount, 3)
                t.expect((extracted.page(at: 2)?.string ?? "").contains("D2P2"))

                let splits = ops.splitDocument(merged, pagesPerChunk: 2)
                t.expectEqual(splits.count, 3)
                t.expectEqual(splits[0].pageCount, 2)
                t.expectEqual(splits[1].pageCount, 2)
                t.expectEqual(splits[2].pageCount, 1)
            }
        }

        // ============================================================
        // Suite 8: 批量水印、页眉页脚与自动页码
        // ============================================================
        t.suite("8. 批量水印与页眉页脚/页码") {
            t.test("指定页范围添加水印、保存重开后一键移除及兼容标准 Watermark") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Page 1 Body", CGSize(width: 595, height: 842)),
                    ("Page 2 Body", CGSize(width: 595, height: 842))
                ])
                let cfg = WatermarkConfig(text: "INTERNAL DRAFT", fontSize: 44, opacity: 0.25, angleDegrees: -30, color: .systemRed, pageIndices: [0])
                let watermarked = DocumentOperations.shared.addWatermark(to: doc, config: cfg)
                t.expectNotNil(watermarked)
                t.expectEqual(watermarked!.pageCount, 2)
                t.expectEqual(watermarked!.page(at: 0)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 1)
                t.expectEqual(watermarked!.page(at: 1)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 0)

                // 保存到磁盘并重新打开后，仍能识别并一键移除水印
                let wmURL = tempRoot.appendingPathComponent("watermarked.pdf")
                t.expect(watermarked!.write(to: wmURL))
                let reopened = PDFDocument(url: wmURL)!
                t.expectEqual(reopened.page(at: 0)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 1)

                // 额外在第二页插入一个标准 PDF /Watermark 标注验证跨工具兼容移除
                let stdWM = PDFAnnotation(bounds: CGRect(x: 50, y: 50, width: 200, height: 60),
                                          forType: PDFAnnotationSubtype(rawValue: "Watermark"), withProperties: nil)
                reopened.page(at: 1)!.addAnnotation(stdWM)

                let removed = DocumentOperations.shared.removeWatermarks(from: reopened)
                t.expectEqual(removed, 2, "应同时移除本应用水印和标准 PDF /Watermark 标注")
                t.expectEqual(reopened.page(at: 0)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 0)
                t.expectEqual(reopened.page(at: 1)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 0)
            }

            t.test("批量添加页眉、页脚与自动页码") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Body One", CGSize(width: 595, height: 842)),
                    ("Body Two", CGSize(width: 595, height: 842)),
                    ("Body Three", CGSize(width: 595, height: 842))
                ])
                let cfg = HeaderFooterConfig(headerText: "PDF Studio 报告", footerText: "内部文档", includePageNumbers: true, fontSize: 10)
                let stamped = DocumentOperations.shared.addHeaderFooter(to: doc, config: cfg)!
                t.expectEqual(stamped.pageCount, 3)
                t.expect((stamped.page(at: 0)?.string ?? "").contains("第 1 / 3 页"))
                t.expect((stamped.page(at: 2)?.string ?? "").contains("第 3 / 3 页"))
                t.expect((stamped.page(at: 1)?.string ?? "").contains("PDF Studio 报告"))
            }
        }

        // ============================================================
        // Suite 9: PDF 加密、元数据与书签增删
        // ============================================================
        t.suite("9. PDF 加密保护、元数据编辑与书签管理") {
            t.test("加密写入 PDF 并验证密码拦截与正确解锁") {
                let doc = MockPDFFactory.makeTextPDF(pages: [("Top Secret Blueprint", CGSize(width: 595, height: 842))])
                let encURL = tempRoot.appendingPathComponent("encrypted.pdf")
                let ok = DocumentOperations.shared.encryptAndWrite(
                    document: doc, to: encURL, userPassword: "user123", ownerPassword: "owner456"
                )
                t.expect(ok)

                let reopened = PDFDocument(url: encURL)!
                t.expect(reopened.isEncrypted, "重新打开应为加密状态")
                t.expect(reopened.isLocked, "未输入密码前应为锁定状态")
                t.expect(!reopened.unlock(withPassword: "wrong_password"), "错误密码应解锁失败")
                t.expect(reopened.unlock(withPassword: "user123"), "正确密码应解锁成功")
                t.expect(!reopened.isLocked)
                t.expect((reopened.page(at: 0)?.string ?? "").contains("Top Secret Blueprint"))
            }

            t.test("文档元数据编辑与持久化读写") {
                let doc = MockPDFFactory.makeTextPDF(pages: [("Metadata Test", CGSize(width: 595, height: 842))])
                DocumentOperations.shared.updateMetadata(
                    of: doc, title: "架构设计书", author: "Dyliu", subject: "PDF 编辑器", keywords: "Swift, PDFKit, macOS"
                )
                let metaURL = tempRoot.appendingPathComponent("meta.pdf")
                t.expect(doc.write(to: metaURL))

                let reloaded = PDFDocument(url: metaURL)!
                let info = DocumentOperations.shared.documentInfo(of: reloaded, url: metaURL)
                t.expectEqual(info.title, "架构设计书")
                t.expectEqual(info.author, "Dyliu")
                t.expectEqual(info.subject, "PDF 编辑器")
                t.expect(info.keywords.contains("PDFKit"))
                t.expect((info.fileSizeBytes ?? 0) > 0)
            }

            t.test("书签新增与删除") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Page 1", CGSize(width: 595, height: 842)),
                    ("Page 2", CGSize(width: 595, height: 842))
                ])
                let bm1 = DocumentOperations.shared.addBookmark(to: doc, title: "封面", pageIndex: 0)
                let bm2 = DocumentOperations.shared.addBookmark(to: doc, title: "正文", pageIndex: 1)
                t.expectNotNil(bm1)
                t.expectNotNil(bm2)
                t.expectEqual(doc.outlineRoot?.numberOfChildren, 2)
                t.expect(DocumentOperations.shared.removeBookmark(bm1!))
                t.expectEqual(doc.outlineRoot?.numberOfChildren, 1)
            }
        }

        // ============================================================
        // Suite 10: 导出 PNG/JPEG、纯文本与标注 Markdown 摘要
        // ============================================================
        t.suite("10. 导出图片、纯文本与标注摘要") {
            t.test("导出高清 PNG 与 JPEG 图片并解码验证") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Export Image Page 1", CGSize(width: 400, height: 300)),
                    ("Export Image Page 2", CGSize(width: 400, height: 300))
                ])
                let imgDir = tempRoot.appendingPathComponent("images")
                let pngs = try DocumentOperations.shared.exportImages(from: doc, format: .png, dpi: 144, baseName: "slide", toDirectory: imgDir)
                let jpgs = try DocumentOperations.shared.exportImages(from: doc, pageIndices: [0], format: .jpeg, dpi: 72, baseName: "thumb", toDirectory: imgDir)

                t.expectEqual(pngs.count, 2)
                t.expectEqual(jpgs.count, 1)
                let decoded = NSImage(contentsOf: pngs[0])
                t.expectNotNil(decoded)
                t.expectApprox(decoded!.size.width, 800, eps: 2, "144 DPI (2x) 导出宽度应为 800px")
            }

            t.test("导出全文纯文本与标注 Markdown 摘要") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("First Section Content", CGSize(width: 595, height: 842)),
                    ("Second Section Content", CGSize(width: 595, height: 842))
                ])
                _ = AnnotationManager.shared.addNote(page: doc.page(at: 0)!, at: CGPoint(x: 100, y: 100), color: .yellow, text: "重要结论")
                _ = AnnotationManager.shared.addStamp(page: doc.page(at: 1)!, at: CGPoint(x: 200, y: 200), text: "已批准", color: .green)

                let txt = DocumentOperations.shared.exportPlainText(from: doc)
                t.expect(txt.contains("First Section Content") && txt.contains("Second Section Content"))

                let md = DocumentOperations.shared.exportAnnotationsSummary(from: doc, documentTitle: "测试合同")
                t.expect(md.contains("# 测试合同 — 标注摘要"))
                t.expect(md.contains("重要结论"))
                t.expect(md.contains("已批准"))
            }
        }

        // ============================================================
        // Suite 11: 撤销重做栈与 RecentFiles 持久化 Mock
        // ============================================================
        t.suite("11. HistoryManager 撤销重做与 RecentFiles Mock") {
            t.test("撤销、重做、分支清空与容量上限淘汰") {
                let hm = HistoryManager(maxCapacity: 3)
                let d0 = MockPDFFactory.makeTextPDF(pages: [("V0", CGSize(width: 200, height: 200))])
                let d1 = MockPDFFactory.makeTextPDF(pages: [("V1", CGSize(width: 200, height: 200))])
                let d2 = MockPDFFactory.makeTextPDF(pages: [("V2", CGSize(width: 200, height: 200))])
                let d3 = MockPDFFactory.makeTextPDF(pages: [("V3", CGSize(width: 200, height: 200))])

                hm.push(document: d0, label: "Op1")
                hm.push(document: d1, label: "Op2")
                hm.push(document: d2, label: "Op3")
                hm.push(document: d3, label: "Op4")
                t.expectEqual(hm.undoStack.count, 3, "超过 maxCapacity=3 应自动淘汰最旧记录")

                let restored = hm.undo(currentDocument: d3)
                t.expectNotNil(restored)
                t.expect(hm.canRedo)

                let redone = hm.redo(currentDocument: d2)
                t.expectNotNil(redone)
                t.expect(!hm.canRedo)

                // 再次 undo 后执行新 push -> redo 栈必须清空
                _ = hm.undo(currentDocument: d3)
                t.expect(hm.canRedo)
                hm.push(document: d1, label: "BranchOp")
                t.expect(!hm.canRedo, "新操作后 redo 栈应清空")
            }

            t.test("RecentFiles 依赖注入 Mock 测试（去重置顶、上限 12、过滤不存在路径）") {
                let suiteName = "com.pdfstudio.mock.\(UUID().uuidString)"
                let mockDefaults = UserDefaults(suiteName: suiteName)!
                defer { mockDefaults.removePersistentDomain(forName: suiteName) }

                var urls: [URL] = []
                for i in 0..<15 {
                    let u = tempRoot.appendingPathComponent("recent_\(i).pdf")
                    try Data("dummy".utf8).write(to: u)
                    urls.append(u)
                    RecentFiles.add(u, storage: mockDefaults)
                }
                let list = RecentFiles.all(storage: mockDefaults)
                t.expectEqual(list.count, 12, "最多保留 12 条最近记录")
                t.expectEqual(list.first?.lastPathComponent, "recent_14.pdf")

                // 重复添加已存在的项应置顶
                RecentFiles.add(urls[5], storage: mockDefaults)
                t.expectEqual(RecentFiles.all(storage: mockDefaults).first?.lastPathComponent, "recent_5.pdf")

                RecentFiles.clear(storage: mockDefaults)
                t.expectEqual(RecentFiles.all(storage: mockDefaults).count, 0)
            }
        }

        // ============================================================
        // Suite 12: Vision OCR 端到端 + Headless UI 集成 + 真实示例文档验收
        // ============================================================
        t.suite("12. Vision OCR、Headless UI 集成与真实文档端到端验收") {
            t.test("OCR 渲染管线 + Mock 识别器多页集成 + Vision 探测验证") {
                let scannedDoc = MockPDFFactory.makeScannedImagePDF(lines: [
                    "PDF STUDIO 2026",
                    "HELLO VISION OCR"
                ])
                let page = scannedDoc.page(at: 0)!
                t.expect((page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                         "扫描件 Mock PDF 原始文本层必须为空")

                // 1. 验证高分栅格化渲染管线（供 Vision OCR 消费）
                let rendered = OCRService.shared.renderPageToCGImage(page, scale: 2.0)
                t.expectNotNil(rendered, "扫描件应成功渲染为高清 CGImage")
                t.expectEqual(rendered!.width, 1200)
                t.expectEqual(rendered!.height, 800)

                // 2. 通过依赖注入 MockOCRRecognizer 验证 OCRService 完整识别管线
                final class MockOCRRecognizer: OCRImageRecognizer {
                    var receivedImageWidths: [Int] = []
                    var receivedLanguages: [[String]] = []
                    func recognize(cgImage: CGImage, pageIndex: Int, languages: [String]) throws -> OCRPageResult {
                        receivedImageWidths.append(cgImage.width)
                        receivedLanguages.append(languages)
                        return OCRPageResult(pageIndex: pageIndex, text: "PDF STUDIO 2026\nHELLO VISION OCR", observationCount: 2)
                    }
                }
                let mockRec = MockOCRRecognizer()
                let mockOCRService = OCRService(recognizer: mockRec)
                let mockRes = try mockOCRService.recognizeText(on: page, pageIndex: 0, scale: 2.0)
                t.expectEqual(mockRes.observationCount, 2)
                t.expect(mockRes.text.contains("PDF STUDIO 2026"))
                t.expectEqual(mockRec.receivedImageWidths, [1200])
                t.expect(mockRec.receivedLanguages.first?.contains("zh-Hans") == true)

                // 3. 尝试真实 Vision 框架识别（若在受限沙盒下无 CVPixelBuffer 权限则降级记录）
                do {
                    let visionRes = try OCRService.shared.recognizeText(on: page, pageIndex: 0)
                    let upper = visionRes.text.uppercased()
                    t.expect(visionRes.observationCount > 0, "Vision OCR 应检测到文本行")
                    t.expect(upper.contains("STUDIO") || upper.contains("OCR"),
                             "Vision 应识别出图片关键词，实际: \(visionRes.text)")
                } catch let err as NSError where err.domain == "com.apple.Vision" {
                    print("     ℹ️ 当前沙盒环境限制 Vision IOSurface (\(err.localizedDescription))，已由 Mock 管线完成验证")
                }
            }

            t.test("Headless MainViewController + Sidebar + Toolbar + StatusBar 集成验证") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()

                let outlined = MockPDFFactory.makeOutlinedPDF()
                vc.loadDocument(outlined)

                // 1. 搜索高亮与循环前后导航
                vc.performSearch("Chapter")
                t.expectEqual(vc.searchResults.count, 3)
                t.expectEqual(vc.searchIndex, 0)
                vc.navigateSearch(forward: true)
                t.expectEqual(vc.searchIndex, 1)
                vc.navigateSearch(forward: false)
                t.expectEqual(vc.searchIndex, 0)
                vc.navigateSearch(forward: false)
                t.expectEqual(vc.searchIndex, 2, "向后循环应回到末尾结果")

                // 2. 主题切换循环
                t.expectEqual(vc.readingTheme, .light)
                vc.handleActionFromMenu(.cycleTheme)
                t.expectEqual(vc.readingTheme, .sepia)
                vc.handleActionFromMenu(.cycleTheme)
                t.expectEqual(vc.readingTheme, .dark)

                // 3. 多视图模式切换
                vc.handleActionFromMenu(.twoUpMode)
                t.expectEqual(vc.pdfView.displayMode, .twoUp)
                vc.handleActionFromMenu(.twoUpContinuousMode)
                t.expectEqual(vc.pdfView.displayMode, .twoUpContinuous)

                // 4. 书签跳转（验证修复后的 SidebarViewController.navigate）
                if let ch3 = outlined.outlineRoot?.child(at: 2) {
                    vc.sidebar.navigate(to: ch3)
                    let idx = outlined.index(for: vc.pdfView.currentPage!)
                    t.expectEqual(idx, 2, "点击第 3 章书签应跳转到第 3 页")
                }

                // 5. 页码直跳与撤销旋转
                vc.gotoPage(1)
                t.expectEqual(outlined.index(for: vc.pdfView.currentPage!), 0)
                vc.handleActionFromMenu(.rotateRight)
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 90)
                t.expect(vc.history.canUndo)
                vc.undoLast()
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 0, "撤销旋转后角度应恢复为 0")

                // 6. 工具栏切换 Tab 保持撤销状态
                vc.toolbar.activeTab = .comment
                vc.toolbar.activeTab = .home
                t.expectEqual(vc.toolbar.activeTab, .home)

                // 7. 手写签名板渲染透明图片
                let sigCanvas = SignatureCanvasView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
                sigCanvas.strokes = [[CGPoint(x: 10, y: 20), CGPoint(x: 90, y: 60), CGPoint(x: 180, y: 30)]]
                t.expectNotNil(sigCanvas.renderTransparentImage())
            }

            t.test("真实文件端到端验收：示例文档.pdf 全链路处理") {
                let sampleURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("示例文档.pdf")
                t.expect(FileManager.default.fileExists(atPath: sampleURL.path), "项目根目录应存在 示例文档.pdf")

                let doc = PDFDocument(url: sampleURL)!
                t.expect(doc.pageCount > 0)
                let info = DocumentOperations.shared.documentInfo(of: doc, url: sampleURL)
                t.expectEqual(info.pageCount, doc.pageCount)

                // 验证样式保真：示例文档正文应检测到 PingFangSC 无衬线字体及原深灰颜色（非纯黑/非宋体）
                if let sampleSel = doc.findString("缩略图", withOptions: []).first {
                    let style = AnnotationManager.shared.detectedTextStyle(for: sampleSel)
                    t.expect(style.font.fontName.contains("PingFang"),
                             "中文正文不应回退为 Times/宋体，实际: \(style.font.fontName)")
                    let rgb = style.color.usingColorSpace(.sRGB) ?? style.color
                    t.expect(rgb.redComponent > 0.2 && rgb.redComponent < 0.5,
                             "应提取原文深灰色而非纯黑，实际 R=\(rgb.redComponent)")

                    // 连续编辑第 1 行后，验证第 3 行提取到的颜色依然是原深灰（不会退化为纯黑）
                    var editedDoc: PDFDocument?
                    let tok = NotificationCenter.default.addObserver(forName: .documentDidReplace, object: nil, queue: nil) { note in
                        editedDoc = note.object as? PDFDocument
                    }
                    defer { NotificationCenter.default.removeObserver(tok) }
                    _ = AnnotationManager.shared.replaceSelectedText(
                        in: doc, selection: sampleSel, with: "缩图",
                        fontSize: style.font.pointSize, textColor: style.color
                    )
                    if let docAfterEdit1 = editedDoc,
                       let line3Sel = docAfterEdit1.findString("编辑文本", withOptions: []).first {
                        let style3 = AnnotationManager.shared.detectedTextStyle(for: line3Sel)
                        let rgb3 = style3.color.usingColorSpace(.sRGB) ?? style3.color
                        t.expect(rgb3.redComponent > 0.2 && rgb3.redComponent < 0.5,
                                 "编辑第 1 行后，第 3 行应仍保留原深灰色而非纯黑，实际 R=\(rgb3.redComponent)")
                    }
                }

                // 添加标注 + 水印 + 导出图片 + 加密保存
                if let firstPage = doc.page(at: 0) {
                    _ = AnnotationManager.shared.addStamp(page: firstPage, at: CGPoint(x: 150, y: 150), text: "验收通过", color: .systemGreen)
                }
                let watermarked = DocumentOperations.shared.addWatermark(
                    to: doc, config: WatermarkConfig(text: "VERIFIED", fontSize: 36, opacity: 0.2)
                )!
                let outDir = tempRoot.appendingPathComponent("sample_out")
                let imgs = try DocumentOperations.shared.exportImages(from: watermarked, pageIndices: [0], format: .png, dpi: 144, baseName: "sample", toDirectory: outDir)
                t.expectEqual(imgs.count, 1)

                let encSample = tempRoot.appendingPathComponent("sample_enc.pdf")
                t.expect(DocumentOperations.shared.encryptAndWrite(document: watermarked, to: encSample, userPassword: "pass", ownerPassword: "owner"))
                let reopened = PDFDocument(url: encSample)!
                t.expect(reopened.unlock(withPassword: "pass"))
                t.expectEqual(reopened.pageCount, doc.pageCount)
            }
        }

        // ============================================================
        // Suite 13: 文本编辑样式（仅改字号/仅改颜色/重复词/自动扩容/混合水印导出）
        // ============================================================
        t.suite("13. 文本编辑样式与边界场景全覆盖") {
            t.test("仅修改字号或仅修改颜色（不改文字内容）必须立即生效且保留同行前后样式") {
                let vc = MainViewController()
                _ = vc.view
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Prefix TargetWord Suffix\nSecond Line Text", CGSize(width: 595, height: 842))
                ])
                vc.loadDocument(doc)

                // 1. 仅改字号：16pt -> 24pt（文字不变）
                let sel1 = vc.document!.findString("TargetWord", withOptions: []).first!
                let style1 = AnnotationManager.shared.detectedTextStyle(for: sel1)
                let changedSize = vc.applyTextEdit(
                    selection: sel1,
                    original: "TargetWord",
                    detectedSize: style1.font.pointSize,
                    detectedColor: style1.color,
                    newText: "TargetWord",
                    newSize: 24,
                    newColor: style1.color
                )
                t.expect(changedSize, "仅修改字号而不改文字内容时必须生效")
                let afterSizeSel = vc.document!.findString("TargetWord", withOptions: []).first!
                let afterSizeStyle = AnnotationManager.shared.detectedTextStyle(for: afterSizeSel)
                t.expectApprox(afterSizeStyle.font.pointSize, 24, eps: 1.0, "目标词字号应更新为 24pt")
                let prefixSel = vc.document!.findString("Prefix", withOptions: []).first!
                t.expectApprox(AnnotationManager.shared.detectedTextStyle(for: prefixSel).font.pointSize, 16, eps: 1.0,
                               "同行前缀未选中部分应保持原 16pt 字号")

                // 2. 仅改颜色：黑色 -> 纯红（文字和字号不变）
                let changedColor = vc.applyTextEdit(
                    selection: afterSizeSel,
                    original: "TargetWord",
                    detectedSize: afterSizeStyle.font.pointSize,
                    detectedColor: afterSizeStyle.color,
                    newText: "TargetWord",
                    newSize: afterSizeStyle.font.pointSize,
                    newColor: NSColor(srgbRed: 0.92, green: 0.10, blue: 0.10, alpha: 1.0)
                )
                t.expect(changedColor, "仅修改颜色而不改文字内容时必须生效")
                let afterColorSel = vc.document!.findString("TargetWord", withOptions: []).first!
                let rgb = AnnotationManager.shared.detectedTextStyle(for: afterColorSel).color.usingColorSpace(.sRGB)!
                t.expect(rgb.redComponent > 0.8 && rgb.greenComponent < 0.25,
                         "目标词颜色应更新为红色，实际 R=\(rgb.redComponent), G=\(rgb.greenComponent)")
            }

            t.test("同页重复词样式精确识别：正文 PDF 不受标题 26pt 白字干扰") {
                let sampleURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("示例文档.pdf")
                let doc = PDFDocument(url: sampleURL)!
                let matches = doc.findString("PDF", withOptions: [])
                t.expect(matches.count >= 2, "示例文档应包含标题与正文多处 PDF 字样")
                let bodyMatch = matches.last!
                let bodyStyle = AnnotationManager.shared.detectedTextStyle(for: bodyMatch)
                t.expectApprox(bodyStyle.font.pointSize, 13, eps: 1.5, "正文 PDF 应检测到 13pt 而非标题 26pt")
                let rgb = bodyStyle.color.usingColorSpace(.sRGB)!
                t.expect(rgb.redComponent < 0.6, "正文 PDF 应为深灰色而非标题白色，实际 R=\(rgb.redComponent)")
            }

            t.test("编辑已有 FreeText 放大字号与改色时自动扩容边界不裁切") {
                let vc = MainViewController()
                _ = vc.view
                let doc = MockPDFFactory.makeTextPDF(pages: [("FreeText Resize", CGSize(width: 595, height: 842))])
                vc.loadDocument(doc)
                let page = vc.document!.page(at: 0)!
                let ft = AnnotationManager.shared.addFreeText(
                    page: page, rect: CGRect(x: 80, y: 500, width: 100, height: 24),
                    text: "短文本", color: .black, size: 12
                )
                let oldHeight = ft.bounds.height
                vc.applyAnnotationEdit(ft, on: page, text: "放大字号后的长文本内容", fontSize: 28, color: .systemBlue)
                t.expectEqual(ft.font?.pointSize, 28)
                t.expect(ft.bounds.height > oldHeight, "字号放大后文本框高度应自动扩容")
            }

            t.test("混合标注（FreeText + 图章 + 水印）导出后仍保留可移除水印") {
                let doc = MockPDFFactory.makeTextPDF(pages: [("Co-Export", CGSize(width: 595, height: 842))])
                let page = doc.page(at: 0)!
                _ = AnnotationManager.shared.addFreeText(page: page, rect: CGRect(x: 60, y: 400, width: 140, height: 30), text: "批注", color: .black, size: 14)
                _ = AnnotationManager.shared.addStamp(page: page, at: CGPoint(x: 260, y: 400), text: "已批准", color: .systemGreen)
                _ = DocumentOperations.shared.addWatermark(to: doc, config: WatermarkConfig(text: "KEEP_REMOVABLE"))

                let exported = AnnotationManager.shared.exportReadyDocument(doc)
                let removed = DocumentOperations.shared.removeWatermarks(from: exported)
                t.expectEqual(removed, 1, "经过 exportReadyDocument 导出后，水印必须依然可一键移除")
            }
        }

        // ============================================================
        // Suite 14: 全部 8 个用户弹窗面板全量 Mock 驱动验收
        // ============================================================
        t.suite("14. 全部 8 个用户弹窗面板全量 Mock 驱动验收") {
            t.test("TextEditPanel / StampPickerPanel / SignaturePanel 全控件交互验证") {
                // 1. TextEditPanel
                let te = TextEditPanel(title: "测试编辑", text: "原文", fontSize: 13, color: .black)
                var teOut: (String, CGFloat, NSColor)?
                te.onConfirm = { teOut = ($0, $1, $2) }
                te.textView.string = "新文本"
                te.fontPopup.selectItem(withTitle: "20")
                te.colorWell.color = .systemRed
                te.simulateConfirm()
                t.expectEqual(teOut?.0, "新文本")
                t.expectEqual(teOut?.1, 20)

                // 2. StampPickerPanel (预设 + 自定义)
                let sp = StampPickerPanel()
                var stampOut: (String, NSColor)?
                sp.onSelect = { stampOut = ($0, $1) }
                sp.simulateSelectPreset(.confidential)
                t.expectEqual(stampOut?.0, "机密")
                sp.customField.stringValue = "财务已核"
                sp.colorWell.color = .systemBlue
                sp.simulateCustomConfirm()
                t.expectEqual(stampOut?.0, "财务已核")

                // 3. SignaturePanel
                let sig = SignaturePanel()
                var sigImg: NSImage?
                sig.onConfirm = { sigImg = $0 }
                sig.canvas.strokes = [[CGPoint(x: 10, y: 10), CGPoint(x: 120, y: 60), CGPoint(x: 200, y: 20)]]
                sig.simulateConfirm()
                t.expectNotNil(sigImg, "签名板应产出非空透明签名图片")
            }

            t.test("WatermarkPanel / HeaderFooterPanel / EncryptPanel / DocumentInfoPanel / OCRResultPanel 验证") {
                // 4. WatermarkPanel
                let wp = WatermarkPanel(totalPages: 4)
                var wmCfg: WatermarkConfig?
                wp.onConfirm = { wmCfg = $0 }
                wp.textField.stringValue = "内部评审"
                wp.sizeField.stringValue = "52"
                wp.angleField.stringValue = "-45"
                wp.rangeField.stringValue = "1-2, 4"
                wp.simulateConfirm()
                t.expectEqual(wmCfg?.text, "内部评审")
                t.expectEqual(wmCfg?.fontSize, 52)
                t.expectEqual(wmCfg?.pageIndices, [0, 1, 3])

                // 5. HeaderFooterPanel
                let hf = HeaderFooterPanel()
                var hfCfg: HeaderFooterConfig?
                hf.onConfirm = { hfCfg = $0 }
                hf.headerField.stringValue = "页眉测试"
                hf.footerField.stringValue = "页脚测试"
                hf.pageNumCheck.state = .on
                hf.sizeField.stringValue = "11"
                hf.simulateConfirm()
                t.expectEqual(hfCfg?.headerText, "页眉测试")
                t.expectEqual(hfCfg?.includePageNumbers, true)
                t.expectEqual(hfCfg?.fontSize, 11)

                // 6. EncryptPanel
                let ep = EncryptPanel()
                var encOut: (String, String)?
                ep.onConfirm = { encOut = ($0, $1) }
                ep.userPass.stringValue = "open123"
                ep.ownerPass.stringValue = "admin456"
                ep.simulateConfirm()
                t.expectEqual(encOut?.0, "open123")
                t.expectEqual(encOut?.1, "admin456")

                // 7. DocumentInfoPanel
                let dummyInfo = DocumentInfo(title: "旧标题", author: "A", subject: "S", keywords: "K",
                                             pageCount: 2, pageSizeDescription: "595 x 842",
                                             versionString: "1.4", isEncrypted: false, isLocked: false, fileSizeBytes: 1024)
                let dp = DocumentInfoPanel(info: dummyInfo)
                var savedMeta: (String, String, String, String)?
                dp.onSave = { savedMeta = ($0, $1, $2, $3) }
                dp.titleField.stringValue = "新标题"
                dp.authorField.stringValue = "新作者"
                dp.simulateSave()
                t.expectEqual(savedMeta?.0, "新标题")
                t.expectEqual(savedMeta?.1, "新作者")

                // 8. OCRResultPanel
                let ocrP = OCRResultPanel(title: "OCR 结果", text: "识别成功文字")
                t.expectEqual(ocrP.textView.string, "识别成功文字")
            }
        }

        // ============================================================
        // Suite 15: 全量用户交互控件 Mock 覆盖（16 工具 / 5 Tab / 状态栏 / 侧边栏 / 画板）
        // ============================================================
        t.suite("15. 全量用户交互控件 Mock 覆盖 (Toolbar / StatusBar / Sidebar / Overlay)") {
            t.test("工具栏全部 16 工具、5 个 Ribbon Tab、颜色/线宽/搜索联动验收") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()
                let doc = MockPDFFactory.makeOutlinedPDF()
                vc.loadDocument(doc)

                // 遍历全部 16 种工具
                for tool in AnnotTool.allCases {
                    vc.toolbar.simulateClickTool(tool)
                    t.expectEqual(vc.pdfView.currentTool, tool)
                    t.expectEqual(vc.toolbar.activeTool, tool)
                }

                // 遍历全部 5 个 Ribbon Tab
                for tab in RibbonTab.allCases {
                    vc.toolbar.activeTab = tab
                    t.expectEqual(vc.toolbar.activeTab, tab)
                }

                // 颜色与线宽联动
                vc.toolbar.simulateColorChange(.systemPurple)
                t.expectEqual(AnnotationManager.shared.strokeColor, .systemPurple)
                vc.toolbar.simulateLineWidthChange("5")
                t.expectEqual(AnnotationManager.shared.lineWidth, 5)

                // 工具栏搜索联动状态栏
                vc.toolbar.simulateSearch("Chapter")
                t.expectEqual(vc.searchResults.count, 3)
                t.expect(vc.statusBar.isSearchNavVisible)
                vc.statusBar.simulateNextSearch()
                t.expectEqual(vc.searchIndex, 1)
                vc.statusBar.simulatePrevSearch()
                t.expectEqual(vc.searchIndex, 0)

                // 状态栏页码直跳与缩放按钮
                vc.statusBar.simulatePageJump("3")
                t.expectEqual(vc.document!.index(for: vc.pdfView.currentPage!), 2)
                vc.statusBar.simulatePrevPage()
                t.expectEqual(vc.document!.index(for: vc.pdfView.currentPage!), 1)
                vc.statusBar.simulateNextPage()
                t.expectEqual(vc.document!.index(for: vc.pdfView.currentPage!), 2)
                let beforeScale = vc.pdfView.scaleFactor
                vc.statusBar.simulateZoomIn()
                t.expect(vc.pdfView.scaleFactor > beforeScale)
                vc.statusBar.simulateZoomOut()
            }

            t.test("侧边栏缩略图/书签/标注筛选、跳转、删除与画板全工具绘制/擦除验收") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()
                let doc = MockPDFFactory.makeOutlinedPDF()
                vc.loadDocument(doc)

                // 书签大纲行数验证
                vc.sidebar.selectTab(1)
                t.expectEqual(vc.sidebar.outlineRowCount, 3)

                // 添加多类标注并在侧边栏筛选与删除
                let p0 = vc.document!.page(at: 0)!
                _ = AnnotationManager.shared.addNote(page: p0, at: CGPoint(x: 120, y: 400), color: .yellow, text: "便签A")
                _ = AnnotationManager.shared.addStamp(page: p0, at: CGPoint(x: 240, y: 400), text: "草稿", color: .gray)
                vc.sidebar.selectTab(2)
                vc.sidebar.selectAnnotationFilter("全部标注")
                t.expectEqual(vc.sidebar.displayedAnnotationCount, 2)
                vc.sidebar.selectAnnotationFilter("便签")
                t.expectEqual(vc.sidebar.displayedAnnotationCount, 1)
                vc.sidebar.selectAnnotationFilter("全部标注")
                vc.sidebar.simulateTapFirstAnnotation()
                vc.sidebar.simulateDeleteFirstAnnotation()
                vc.sidebar.rebuildAnnotations()
                t.expectEqual(vc.sidebar.displayedAnnotationCount, 1, "点击侧边栏删除按钮应移除对应标注")

                // 模拟 DrawingOverlayDelegate 完成画笔、直线、箭头、矩形、椭圆、密文、擦除
                let overlay = DrawingOverlay(frame: vc.pdfView.bounds)
                let ptA = vc.pdfView.convert(CGPoint(x: 100, y: 500), from: p0)
                let ptB = vc.pdfView.convert(CGPoint(x: 220, y: 580), from: p0)
                vc.pdfView.drawingOverlay(overlay, finished: [ptA, ptB], tool: .ink)
                vc.pdfView.drawingOverlay(overlay, finished: [ptA, ptB], tool: .line)
                vc.pdfView.drawingOverlay(overlay, finished: [ptA, ptB], tool: .arrow)
                vc.pdfView.drawingOverlay(overlay, finished: [ptA, ptB], tool: .square)
                vc.pdfView.drawingOverlay(overlay, finished: [ptA, ptB], tool: .circle)
                vc.pdfView.drawingOverlay(overlay, finished: [ptA, ptB], tool: .redact)
                let beforeErase = p0.annotations.count
                t.expect(beforeErase >= 6, "画板代理应成功写入全部 6 类绘图/密文标注")
                vc.pdfView.drawingOverlay(overlay, eraseAt: ptA)
                t.expect(p0.annotations.count < beforeErase, "画板橡皮擦应成功擦除命中标注")
            }
        }

        // ============================================================
        // Suite 16: 深度回归验收（同行重复词 / 元数据书签水印保真 / 旋转缩放 / 便签改色 / 选中态清理）
        // ============================================================
        t.suite("16. 深度回归验收（同行重复词 / 书签元数据水印保真 / 旋转缩放 / 便签改色）") {
            t.test("同行重复词精确定位：选中同行第 2 个 PDF 替换不影响第 1 个 PDF") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Alpha PDF and PDF Beta", CGSize(width: 595, height: 842))
                ])
                var replacedDoc: PDFDocument?
                let tok = NotificationCenter.default.addObserver(forName: .documentDidReplace, object: nil, queue: nil) { note in
                    replacedDoc = note.object as? PDFDocument
                }
                defer { NotificationCenter.default.removeObserver(tok) }

                let matches = doc.findString("PDF", withOptions: [])
                t.expectEqual(matches.count, 2, "同行应匹配到 2 处 PDF")
                let secondMatch = matches[1]
                let count = AnnotationManager.shared.replaceSelectedText(
                    in: doc, selection: secondMatch, with: "DOC", fontSize: 16, textColor: .systemBlue
                )
                t.expectEqual(count, 1)
                let after = (replacedDoc?.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                t.expect(after.contains("Alpha PDF and DOC Beta"),
                         "应精准替换第 2 个 PDF 而不影响第 1 个，实际: \(after)")
            }

            t.test("文本编辑、密文涂黑、页眉页脚与导出全链路无损保留书签、元数据、水印与未编辑页标注") {
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Page1 SecretWord OriginalText", CGSize(width: 595, height: 842)),
                    ("Page2 Untouched Content", CGSize(width: 595, height: 842))
                ])
                DocumentOperations.shared.updateMetadata(
                    of: doc, title: "关键合同", author: "Tester", subject: "验收", keywords: "PDF, Keep"
                )
                _ = DocumentOperations.shared.addBookmark(to: doc, title: "第一章", pageIndex: 0)
                _ = DocumentOperations.shared.addBookmark(to: doc, title: "第二章", pageIndex: 1)
                _ = DocumentOperations.shared.addWatermark(to: doc, config: WatermarkConfig(text: "DRAFT_WM"))
                _ = AnnotationManager.shared.addNote(page: doc.page(at: 0)!, at: CGPoint(x: 80, y: 300), color: .systemYellow, text: "P1便签")
                _ = AnnotationManager.shared.addNote(page: doc.page(at: 1)!, at: CGPoint(x: 80, y: 300), color: .systemGreen, text: "P2便签")

                var latestDoc: PDFDocument = doc
                let tok = NotificationCenter.default.addObserver(forName: .documentDidReplace, object: nil, queue: nil) { note in
                    if let d = note.object as? PDFDocument { latestDoc = d }
                }
                defer { NotificationCenter.default.removeObserver(tok) }

                // 1. 文本编辑第 1 页
                let sel = doc.findString("OriginalText", withOptions: []).first!
                t.expectEqual(AnnotationManager.shared.replaceSelectedText(in: doc, selection: sel, with: "UpdatedText", fontSize: 16), 1)
                t.expectEqual(DocumentOperations.shared.documentInfo(of: latestDoc).title, "关键合同", "文本编辑后元数据标题应保留")
                t.expectEqual(latestDoc.outlineRoot?.numberOfChildren, 2, "文本编辑后书签大纲应完整保留")
                t.expectEqual(latestDoc.page(at: 0)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 1, "第 1 页水印不应被文本编辑烧死")
                t.expectEqual(latestDoc.page(at: 1)!.annotations.filter { $0.type == "Text" }.count, 1, "第 2 页便签不应因编辑第 1 页而丢失")

                // 2. 密文涂黑第 1 页
                let secSel = latestDoc.findString("SecretWord", withOptions: []).first!
                _ = AnnotationManager.shared.addRedaction(page: latestDoc.page(at: 0)!, rect: secSel.bounds(for: latestDoc.page(at: 0)!).insetBy(dx: -2, dy: -2))
                let redacted = AnnotationManager.shared.applyRedactions(in: latestDoc)
                t.expectEqual(redacted.appliedCount, 1)
                t.expectEqual(DocumentOperations.shared.documentInfo(of: redacted.document).author, "Tester", "密文涂黑后作者元数据应保留")
                t.expectEqual(redacted.document.outlineRoot?.numberOfChildren, 2, "密文涂黑后书签应保留")
                t.expectEqual(redacted.document.page(at: 1)!.annotations.filter { $0.type == "Text" }.count, 1, "未涂黑第 2 页的便签应保留")

                // 3. 页眉页脚
                let withHF = DocumentOperations.shared.addHeaderFooter(
                    to: redacted.document,
                    config: HeaderFooterConfig(headerText: "页眉保留校验", footerText: "", includePageNumbers: true)
                )!
                t.expectEqual(DocumentOperations.shared.documentInfo(of: withHF).title, "关键合同", "添加页眉页脚后元数据应保留")
                t.expectEqual(withHF.outlineRoot?.numberOfChildren, 2, "添加页眉页脚后书签应保留")
                t.expectEqual(withHF.page(at: 0)!.annotations.filter { DocumentOperations.isWatermarkAnnotation($0) }.count, 1, "添加页眉页脚后水印仍应可移除")

                // 4. 混合导出 exportReadyDocument
                _ = AnnotationManager.shared.addFreeText(page: withHF.page(at: 0)!, rect: CGRect(x: 60, y: 200, width: 120, height: 30), text: "导出测试", color: .black, size: 14)
                let exported = AnnotationManager.shared.exportReadyDocument(withHF)
                t.expectEqual(DocumentOperations.shared.documentInfo(of: exported).title, "关键合同", "导出后元数据应保留")
                t.expectEqual(exported.outlineRoot?.numberOfChildren, 2, "导出后书签大纲应保留")
                t.expectEqual(DocumentOperations.shared.removeWatermarks(from: exported), 2, "最终导出文档的 2 页水印仍可一键移除")
            }

            t.test("旋转 90° 后适宽/适页缩放校正 + 便签改色生效 + 观察者安全释放") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()
                let doc = MockPDFFactory.makeTextPDF(pages: [("Rotate Zoom Test", CGSize(width: 595, height: 842))])
                vc.loadDocument(doc)

                // 未旋转时适宽比例 = viewWidth / 595
                vc.handleActionFromMenu(.fitWidth)
                let unrotatedScale = vc.pdfView.scaleFactor
                // 旋转 90° 后有效宽度变为 842，适宽比例应显著变小（约 595/842 倍）
                vc.handleActionFromMenu(.rotateRight)
                vc.handleActionFromMenu(.fitWidth)
                let rotatedScale = vc.pdfView.scaleFactor
                t.expectApprox(rotatedScale / unrotatedScale, 595.0 / 842.0, eps: 0.05,
                               "旋转 90° 后适宽缩放比例应按交换后的 842 宽度计算")

                // 便签双击编辑改色必须更新 annot.color
                let page = vc.document!.page(at: 0)!
                let note = AnnotationManager.shared.addNote(page: page, at: CGPoint(x: 100, y: 200), color: .systemYellow, text: "旧便签")
                vc.applyAnnotationEdit(note, on: page, text: "新便签", fontSize: 13, color: .systemGreen)
                t.expectEqual(note.contents, "新便签")
                let noteRGB = note.color.usingColorSpace(.sRGB)!
                t.expect(noteRGB.greenComponent > 0.5 && noteRGB.redComponent < 0.4,
                         "编辑便签颜色应同步写入 annot.color，实际 R=\(noteRGB.redComponent), G=\(noteRGB.greenComponent)")
            }
            t.test("顶部常驻「撤回 / 下一步」按钮全标签可见、逐步撤回恢复与高亮置灰联动验收") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()
                let doc = MockPDFFactory.makeTextPDF(pages: [("Undo Redo Button Test", CGSize(width: 595, height: 842))])
                vc.loadDocument(doc)

                // 1. 切换全部 5 个标签页，撤回与下一步按钮均保持常驻可见
                for tab in RibbonTab.allCases {
                    vc.toolbar.activeTab = tab
                    t.expect(vc.toolbar.isQuickUndoVisible, "切换到「\(tab.label)」标签时撤回按钮必须常驻可见")
                    t.expect(vc.toolbar.isQuickRedoVisible, "切换到「\(tab.label)」标签时下一步按钮必须常驻可见")
                }

                // 2. 初始无历史操作：两个按钮均不高亮、不可用
                t.expect(!vc.toolbar.isUndoEnabled && !vc.toolbar.isUndoHighlighted, "无上一步时撤回按钮不应高亮")
                t.expect(!vc.toolbar.isRedoEnabled && !vc.toolbar.isRedoHighlighted, "无下一步时下一步按钮不应高亮")

                // 3. 第 1 步操作（旋转 90°）：撤回高亮，下一步仍不高亮
                vc.handleActionFromMenu(.rotateRight)
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 90)
                t.expect(vc.toolbar.isUndoEnabled && vc.toolbar.isUndoHighlighted, "有可撤回操作时撤回按钮必须高亮")
                t.expect(!vc.toolbar.isRedoEnabled && !vc.toolbar.isRedoHighlighted, "未撤回前下一步按钮不应高亮")

                // 4. 第 2 步操作（再旋转 90° -> 180°）
                vc.handleActionFromMenu(.rotateRight)
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 180)
                t.expect(vc.toolbar.isUndoHighlighted)
                t.expect(!vc.toolbar.isRedoHighlighted)

                // 5. 点一下「撤回」：取消第 2 步（回到 90°），撤回与下一步均高亮
                vc.toolbar.simulateClickQuickUndo()
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 90, "点一次撤回应回到上一步 90°")
                t.expect(vc.toolbar.isUndoHighlighted, "仍有第 1 步可撤回，撤回按钮保持高亮")
                t.expect(vc.toolbar.isRedoHighlighted, "撤回后下一步按钮必须立即高亮")

                // 6. 再点一下「撤回」：取消第 1 步（回到 0°），撤回熄灭、下一步保持高亮
                vc.toolbar.simulateClickQuickUndo()
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 0, "再点一次撤回应回到初始 0°")
                t.expect(!vc.toolbar.isUndoEnabled && !vc.toolbar.isUndoHighlighted, "已无上一步，撤回按钮必须取消高亮")
                t.expect(vc.toolbar.isRedoHighlighted, "此时仍有 2 步可恢复，下一步按钮保持高亮")

                // 7. 点一下「下一步」：恢复第 1 步（回到 90°），两个按钮均高亮
                vc.toolbar.simulateClickQuickRedo()
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 90, "点一次下一步应恢复到 90°")
                t.expect(vc.toolbar.isUndoHighlighted)
                t.expect(vc.toolbar.isRedoHighlighted)

                // 8. 再点一下「下一步」：恢复第 2 步（回到 180°），下一步熄灭、撤回保持高亮
                vc.toolbar.simulateClickQuickRedo()
                t.expectEqual(vc.document?.page(at: 0)?.rotation, 180, "再点一次下一步应恢复到 180°")
                t.expect(vc.toolbar.isUndoHighlighted)
                t.expect(!vc.toolbar.isRedoEnabled && !vc.toolbar.isRedoHighlighted, "已无下一步，下一步按钮必须取消高亮")

                // 9. 撤回 1 步后执行新操作（分支覆盖）：下一步立即取消高亮
                vc.toolbar.simulateClickQuickUndo()
                t.expect(vc.toolbar.isRedoHighlighted)
                _ = AnnotationManager.shared.addNote(page: vc.document!.page(at: 0)!, at: CGPoint(x: 120, y: 200), color: .systemYellow, text: "新分支")
                t.expect(!vc.toolbar.isRedoEnabled && !vc.toolbar.isRedoHighlighted, "产生新操作分支后下一步按钮必须取消高亮")
            }
        }

        // ============================================================
        // Suite 17: 真实用户像素级与边界 Bug 回归验收
        // ============================================================
        t.suite("17. 真实用户像素级与边界 Bug 回归验收") {
            t.test("自由画笔 Ink 落点精准无双倍偏移，且拖拽移动后像素同步跟随") {
                func countNonWhite(_ page: PDFPage, in box: CGRect) -> Int {
                    guard let img = OCRService.shared.renderPageToCGImage(page, scale: 1.0),
                          let data = img.dataProvider?.data,
                          let ptr = CFDataGetBytePtr(data) else { return 0 }
                    let w = img.width, h = img.height, bpr = img.bytesPerRow, bpp = img.bitsPerPixel / 8
                    let x0 = max(0, Int(box.minX)), x1 = min(w - 1, Int(box.maxX))
                    let y0 = max(0, Int(CGFloat(h) - box.maxY)), y1 = min(h - 1, Int(CGFloat(h) - box.minY))
                    guard x0 <= x1, y0 <= y1 else { return 0 }
                    var c = 0
                    for y in y0...y1 {
                        for x in x0...x1 {
                            let off = y * bpr + x * bpp
                            if ptr[off] < 245 || ptr[off + 1] < 245 || ptr[off + 2] < 245 { c += 1 }
                        }
                    }
                    return c
                }

                let doc = PDFDocument()
                doc.insert(DocumentOperations.shared.createBlankPage(size: CGSize(width: 400, height: 400))!, at: 0)
                let page = doc.page(at: 0)!
                // 在 (200, 200) -> (280, 280) 画笔：修复前会双倍偏移飞到 (400, 400) 完全消失
                t.expect(AnnotationManager.shared.addInk(
                    page: page,
                    points: [CGPoint(x: 200, y: 200), CGPoint(x: 280, y: 280)],
                    color: .systemRed, width: 4
                ))
                let inTarget = countNonWhite(page, in: CGRect(x: 192, y: 192, width: 96, height: 96))
                let total = countNonWhite(page, in: CGRect(x: 0, y: 0, width: 400, height: 400))
                t.expect(inTarget > 200 && inTarget == total,
                         "画笔像素必须 100% 落在用户绘制区域内，实际 inTarget=\(inTarget), total=\(total)")

                // 拖拽移动 (-120, -120) 后应精准落在新位置 (80..160, 80..160)
                let annot = page.annotations.first!
                AnnotationManager.shared.moveAnnotation(annot, by: CGPoint(x: -120, y: -120), on: page)
                let afterOld = countNonWhite(page, in: CGRect(x: 192, y: 192, width: 96, height: 96))
                let afterNew = countNonWhite(page, in: CGRect(x: 72, y: 72, width: 96, height: 96))
                t.expectEqual(afterOld, 0, "移动后原位置不应残留像素")
                t.expect(afterNew > 200, "移动后笔迹应完整渲染在新位置，实际 afterNew=\(afterNew)")
            }

            t.test("编辑示例文档蓝底白字标题自动采样蓝底，不挖白洞、白字不隐身") {
                let sampleURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("示例文档.pdf")
                let doc = PDFDocument(url: sampleURL)!
                let titleSel = doc.findString("PDF Studio", withOptions: []).first!
                let titleRect = titleSel.bounds(for: doc.page(at: 0)!)
                var edited: PDFDocument?
                let tok = NotificationCenter.default.addObserver(forName: .documentDidReplace, object: nil, queue: nil) { n in
                    edited = n.object as? PDFDocument
                }
                defer { NotificationCenter.default.removeObserver(tok) }

                t.expectEqual(AnnotationManager.shared.replaceSelectedText(
                    in: doc, selection: titleSel, with: "PDF Pro", fontSize: 26, textColor: .white
                ), 1)
                let img = OCRService.shared.renderPageToCGImage(edited!.page(at: 0)!, scale: 1.0)!
                let ptr = CFDataGetBytePtr(img.dataProvider!.data!)!
                let x = Int(titleRect.minX)
                let y = img.height - Int(titleRect.minY) - 2
                let off = y * img.bytesPerRow + x * (img.bitsPerPixel / 8)
                let r = Int(ptr[off]), g = Int(ptr[off + 1]), b = Int(ptr[off + 2])
                t.expect(b > r + 40 && r < 100,
                         "编辑蓝底标题后背景必须保持蓝色而非纯白洞，实际 RGB=(\(r),\(g),\(b))")
            }

            t.test("搜索后撤回/替换文档自动同步搜索选区 + 边缘放图章/文本框不越界") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("Hello Alpha World\nAlpha Again", CGSize(width: 595, height: 842))
                ])
                vc.loadDocument(doc)

                // 搜索 Alpha -> 2 个结果
                vc.toolbar.simulateSearch("Alpha")
                t.expectEqual(vc.searchResults.count, 2)

                // 编辑第 1 个 Alpha 为 Beta 后，搜索结果应自动刷新为新文档的 1 个结果且指向新文档页面
                let firstSel = vc.document!.findString("Alpha", withOptions: []).first!
                t.expectEqual(AnnotationManager.shared.replaceSelectedText(
                    in: vc.document!, selection: firstSel, with: "Beta", fontSize: 16
                ), 1)
                t.expectEqual(vc.searchResults.count, 1, "文档替换后搜索结果应自动刷新为新文档的匹配数")
                t.expect(vc.searchResults.first?.pages.first === vc.document?.page(at: 0),
                         "刷新后的搜索选区必须指向新文档页面而非已废弃的旧文档")

                // 在页面最右下角边缘点击放置图章与文本框，必须被约束在页面边界内
                let page = vc.document!.page(at: 0)!
                let pageBox = page.bounds(for: .mediaBox)
                let edgeStamp = AnnotationManager.shared.addStamp(page: page, at: CGPoint(x: 590, y: 5), text: "已批准", color: .systemGreen)
                let edgeFT = AnnotationManager.shared.addFreeText(page: page, rect: CGRect(x: 550, y: -10, width: 200, height: 40), text: "边缘文本", color: .black, size: 14)
                t.expect(pageBox.contains(edgeStamp.bounds), "边缘图章必须完全落在页面内，实际 \(edgeStamp.bounds)")
                t.expect(pageBox.contains(edgeFT.bounds), "边缘文本框必须完全落在页面内，实际 \(edgeFT.bounds)")
            }

            t.test("跨多行选中文本编辑：保持多行/合并单行/新增换行 + 首行前缀与末行后缀无损 + 撤回恢复") {
                let vc = MainViewController()
                _ = vc.view
                vc.view.layoutSubtreeIfNeeded()
                let doc = MockPDFFactory.makeTextPDF(pages: [
                    ("PrefixOne OldTailOne\nOldHeadTwo SuffixTwo\nThird Untouched Line", CGSize(width: 595, height: 842))
                ])
                vc.loadDocument(doc)

                // 1. 构造跨 2 行选区：第 1 行选中 OldTailOne，第 2 行选中 OldHeadTwo
                let seg1 = vc.document!.findString("OldTailOne", withOptions: []).first!
                let seg2 = vc.document!.findString("OldHeadTwo", withOptions: []).first!
                let multiSel = seg1.copy() as! PDFSelection
                multiSel.add(seg2)

                let ok1 = vc.applyTextEdit(
                    selection: multiSel,
                    original: "OldTailOne\nOldHeadTwo",
                    detectedSize: 16,
                    detectedColor: .black,
                    newText: "NewTailOne\nNewHeadTwo",
                    newSize: 16,
                    newColor: .systemBlue
                )
                t.expect(ok1, "跨 2 行替换必须生效")
                let text1 = vc.document!.page(at: 0)?.string ?? ""
                t.expect(text1.contains("PrefixOne NewTailOne"), "第 1 行未选中前缀与新尾段应完整拼接，实际: \(text1)")
                t.expect(text1.contains("NewHeadTwo SuffixTwo"), "第 2 行新首段与未选中后缀应完整拼接，实际: \(text1)")
                t.expect(text1.contains("Third Untouched Line"), "第 3 行未涉及文本应保持不变")
                t.expect(!text1.contains("OldTailOne") && !text1.contains("OldHeadTwo"), "旧的跨行文本应彻底清除")

                // 撤回 -> 恢复原两行；下一步 -> 恢复修改后两行
                vc.undoLast()
                let afterUndo = vc.document!.page(at: 0)?.string ?? ""
                t.expect(afterUndo.contains("OldTailOne") && afterUndo.contains("OldHeadTwo"), "撤回应还原跨行编辑前内容")
                vc.redoLast()
                let afterRedo = vc.document!.page(at: 0)?.string ?? ""
                t.expect(afterRedo.contains("NewTailOne") && afterRedo.contains("NewHeadTwo"), "下一步应恢复跨行编辑后内容")

                // 2. 跨 2 行选区合并为 1 行：验证第 3 行自动上移补齐空行间距
                let thirdBeforeY = vc.document!.findString("Third Untouched Line", withOptions: []).first!
                    .bounds(for: vc.document!.page(at: 0)!).midY
                let s1 = vc.document!.findString("NewTailOne", withOptions: []).first!
                let s2 = vc.document!.findString("NewHeadTwo", withOptions: []).first!
                let collapseSel = s1.copy() as! PDFSelection
                collapseSel.add(s2)
                let ok2 = vc.applyTextEdit(
                    selection: collapseSel,
                    original: "NewTailOne\nNewHeadTwo",
                    detectedSize: 16,
                    detectedColor: .systemBlue,
                    newText: "MergedSingleLine",
                    newSize: 16,
                    newColor: .black
                )
                t.expect(ok2, "跨 2 行合并为单行必须生效")
                let text2 = vc.document!.page(at: 0)?.string ?? ""
                t.expect(text2.contains("PrefixOne MergedSingleLine SuffixTwo"),
                         "合并单行后应保留首行前缀与末行后缀，实际: \(text2)")
                t.expect(!text2.contains("NewHeadTwo"), "第 2 行旧选中内容必须清除")
                let thirdAfterY = vc.document!.findString("Third Untouched Line", withOptions: []).first!
                    .bounds(for: vc.document!.page(at: 0)!).midY
                t.expect(thirdAfterY > thirdBeforeY + 10,
                         "合并 2 行为 1 行后，下方行应自动上移消除空白间距，原 Y=\(thirdBeforeY), 新 Y=\(thirdAfterY)")

                // 3. 真实示例文档.pdf 跨行编辑 + 扩展为 3 行（验证下方「4. 保存」自动下移且不丢失）
                let sampleURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("示例文档.pdf")
                let sampleDoc = PDFDocument(url: sampleURL)!
                let samplePage = sampleDoc.page(at: 0)!
                let line4BeforeY = sampleDoc.findString("4. 保存", withOptions: []).first!
                    .bounds(for: samplePage).midY
                let sampleLines = samplePage.selection(for: samplePage.bounds(for: .mediaBox))?.selectionsByLine() ?? []
                if let l1 = sampleLines.first(where: { ($0.string ?? "").contains("编辑文本") }),
                   let l2 = sampleLines.first(where: { ($0.string ?? "").contains("然后选中") }) {
                    let b1 = l1.bounds(for: samplePage)
                    let b2 = l2.bounds(for: samplePage)
                    if let realMulti = samplePage.selection(
                        from: CGPoint(x: b1.midX, y: b1.midY),
                        to: CGPoint(x: b2.midX, y: b2.midY)
                    ) {
                        var replacedSample: PDFDocument?
                        let tok = NotificationCenter.default.addObserver(forName: .documentDidReplace, object: nil, queue: nil) { n in
                            replacedSample = n.object as? PDFDocument
                        }
                        defer { NotificationCenter.default.removeObserver(tok) }

                        let cnt = AnnotationManager.shared.replaceSelectedText(
                            in: sampleDoc,
                            selection: realMulti,
                            with: "跨行第一段\n跨行第二段\n跨行第三段",
                            fontSize: 13
                        )
                        t.expect(cnt >= 2, "示例文档真实跨行选区应命中至少 2 行，实际 \(cnt)")
                        let sampleAfter = replacedSample?.page(at: 0)?.string ?? ""
                        t.expect(sampleAfter.contains("跨行第一段") && sampleAfter.contains("跨行第二段") && sampleAfter.contains("跨行第三段"),
                                 "示例文档跨行扩展为 3 行后三段新文本均应生效")
                        let line4AfterSel = replacedSample?.findString("4. 保存", withOptions: []).first
                        t.expectNotNil(line4AfterSel, "跨行扩展为 3 行后下方「4. 保存」必须完整保留不被覆盖")
                        if let line4AfterSel, let outPage = replacedSample?.page(at: 0) {
                            let line4AfterY = line4AfterSel.bounds(for: outPage).midY
                            t.expect(line4AfterY < line4BeforeY - 15,
                                     "扩展为 3 行后下方「4. 保存」应自动下移让出空间，原 Y=\(line4BeforeY), 新 Y=\(line4AfterY)")
                        }
                    }
                }
            }
        }

        t.printSummaryAndExit()
    }
}
