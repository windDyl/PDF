import AppKit
import PDFKit
import Vision

/// 单页 OCR 识别结果
struct OCRPageResult {
    let pageIndex: Int
    let text: String
    let observationCount: Int
}

/// 可注入的 OCR 引擎协议（便于在无 Vision/受限沙盒环境下进行 Mock 测试）
protocol OCRImageRecognizer {
    func recognize(cgImage: CGImage, pageIndex: Int, languages: [String]) throws -> OCRPageResult
}

/// 默认基于 macOS 原生 Vision 框架的识别器（含 GPU/ANE -> CPU -> Fast 自动降级）
final class VisionOCRRecognizer: OCRImageRecognizer {
    func recognize(cgImage: CGImage, pageIndex: Int, languages: [String]) throws -> OCRPageResult {
        let runRequest: (VNRequestTextRecognitionLevel, Bool) throws -> [String] = { level, cpuOnly in
            var lines: [String] = []
            var reqErr: Error?
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    reqErr = error
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let sorted = observations.sorted { lhs, rhs in
                    let yDiff = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
                    if yDiff > 0.015 {
                        return lhs.boundingBox.midY > rhs.boundingBox.midY
                    }
                    return lhs.boundingBox.minX < rhs.boundingBox.minX
                }
                for obs in sorted {
                    if let top = obs.topCandidates(1).first {
                        lines.append(top.string)
                    }
                }
            }
            request.recognitionLevel = level
            request.usesLanguageCorrection = (level == .accurate)
            request.recognitionLanguages = languages
            if cpuOnly {
                request.usesCPUOnly = true
            }
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            if let err = reqErr { throw err }
            return lines
        }

        let recognizedLines: [String]
        do {
            recognizedLines = try runRequest(.accurate, false)
        } catch {
            do {
                recognizedLines = try runRequest(.accurate, true)
            } catch {
                recognizedLines = try runRequest(.fast, true)
            }
        }

        let joined = recognizedLines.joined(separator: "\n")
        return OCRPageResult(pageIndex: pageIndex, text: joined, observationCount: recognizedLines.count)
    }
}

/// 基于 macOS 原生 Vision 框架的 OCR 文字识别服务（支持中英文）
final class OCRService {

    static let shared = OCRService()
    var recognizer: OCRImageRecognizer = VisionOCRRecognizer()

    init(recognizer: OCRImageRecognizer = VisionOCRRecognizer()) {
        self.recognizer = recognizer
    }

    /// 同步识别单页 PDF（可在后台线程调用）
    func recognizeText(on page: PDFPage,
                       pageIndex: Int = 0,
                       scale: CGFloat = 2.5,
                       languages: [String] = ["zh-Hans", "zh-Hant", "en-US"]) throws -> OCRPageResult {
        guard let cgImage = renderPageToCGImage(page, scale: scale) else {
            return OCRPageResult(pageIndex: pageIndex, text: "", observationCount: 0)
        }
        return try recognizer.recognize(cgImage: cgImage, pageIndex: pageIndex, languages: languages)
    }

    /// 识别文档指定页集合（异步返回合并文本）
    func recognizeDocument(_ document: PDFDocument,
                           pageIndices: [Int]? = nil,
                           scale: CGFloat = 2.5,
                           completion: @escaping (Result<[OCRPageResult], Error>) -> Void) {
        let indices = pageIndices ?? Array(0..<document.pageCount)
        DispatchQueue.global(qos: .userInitiated).async {
            var results: [OCRPageResult] = []
            do {
                for idx in indices {
                    guard idx >= 0, idx < document.pageCount, let page = document.page(at: idx) else { continue }
                    let res = try self.recognizeText(on: page, pageIndex: idx, scale: scale)
                    results.append(res)
                }
                DispatchQueue.main.async {
                    completion(.success(results))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }

    /// 将 PDFPage 渲染为高清白底 CGImage，供 Vision 识别
    func renderPageToCGImage(_ page: PDFPage, scale: CGFloat = 2.5) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let width = max(1, Int(bounds.width * scale))
        let height = max(1, Int(bounds.height * scale))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }
}
