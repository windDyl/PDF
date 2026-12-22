import AppKit

/// 阅读背景主题
enum ReadingTheme: String, CaseIterable {
    case light, dark, sepia

    var label: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "夜间"
        case .sepia: return "护眼"
        }
    }

    var next: ReadingTheme {
        switch self {
        case .light: return .sepia
        case .sepia: return .dark
        case .dark: return .light
        }
    }

    var canvasColor: NSColor {
        switch self {
        case .light: return Theme.canvasBG
        case .dark: return Theme.canvasBGDark
        case .sepia: return Theme.canvasBGSepia
        }
    }
}

/// 预设图章样式
enum StampPreset: String, CaseIterable {
    case approved = "已批准"
    case confidential = "机密"
    case draft = "草稿"
    case reviewed = "已审阅"
    case urgent = "紧急"
    case void = "作废"

    var color: NSColor {
        switch self {
        case .approved: return NSColor(calibratedRed: 0.12, green: 0.58, blue: 0.28, alpha: 1)
        case .confidential: return NSColor(calibratedRed: 0.82, green: 0.14, blue: 0.14, alpha: 1)
        case .draft: return NSColor(calibratedRed: 0.42, green: 0.46, blue: 0.52, alpha: 1)
        case .reviewed: return NSColor(calibratedRed: 0.10, green: 0.40, blue: 0.82, alpha: 1)
        case .urgent: return NSColor(calibratedRed: 0.88, green: 0.38, blue: 0.05, alpha: 1)
        case .void: return NSColor(calibratedRed: 0.55, green: 0.10, blue: 0.18, alpha: 1)
        }
    }
}

/// 全局配色与常量（对标主流专业 PDF 编辑器风格）
enum Theme {
    static let accent = NSColor(calibratedRed: 0.10, green: 0.40, blue: 0.82, alpha: 1.0)
    static let accentLight = NSColor(calibratedRed: 0.93, green: 0.96, blue: 1.0, alpha: 1.0)
    static let canvasBG = NSColor(calibratedWhite: 0.78, alpha: 1.0)
    static let canvasBGDark = NSColor(calibratedWhite: 0.16, alpha: 1.0)
    static let canvasBGSepia = NSColor(calibratedRed: 0.93, green: 0.89, blue: 0.80, alpha: 1.0)
    static let toolbarBG = NSColor(calibratedWhite: 0.97, alpha: 1.0)
    static let toolbarBGDark = NSColor(calibratedWhite: 0.20, alpha: 1.0)
    static let separator = NSColor(calibratedWhite: 0.85, alpha: 1.0)
    static let textPrimary = NSColor.labelColor
    static let textSecondary = NSColor.secondaryLabelColor
    static let toolSize: CGFloat = 34
    static let toolbarHeight: CGFloat = 88
    static let statusHeight: CGFloat = 28
    static let sidebarWidth: CGFloat = 240
}

/// 标注与编辑工具
enum AnnotTool: String, CaseIterable {
    case select, highlight, underline, strikeOut
    case ink, line, arrow, square, circle
    case note, freeText, stamp, signature
    case textEdit, redact, eraser

    var label: String {
        switch self {
        case .select: return "选择"
        case .highlight: return "高亮"
        case .underline: return "下划线"
        case .strikeOut: return "删除线"
        case .ink: return "画笔"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .square: return "矩形"
        case .circle: return "椭圆"
        case .note: return "便签"
        case .freeText: return "文本"
        case .stamp: return "图章"
        case .signature: return "签名"
        case .textEdit: return "编辑文本"
        case .redact: return "涂黑"
        case .eraser: return "擦除"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        case .ink: return "pencil"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .square: return "square"
        case .circle: return "circle"
        case .note: return "note.text"
        case .freeText: return "text.cursor"
        case .stamp: return "checkmark.seal"
        case .signature: return "signature"
        case .textEdit: return "square.and.pencil"
        case .redact: return "rectangle.fill"
        case .eraser: return "eraser"
        }
    }

    /// 是否基于文本选择工作（需事件穿透给 PDFView）
    var usesTextSelection: Bool {
        switch self {
        case .select, .highlight, .underline, .strikeOut, .textEdit: return true
        default: return false
        }
    }
}

/// 通知名
extension Notification.Name {
    static let toolChanged = Notification.Name("toolChanged")
    static let annotationDidChange = Notification.Name("annotationDidChange")
    static let documentDidChange = Notification.Name("documentDidChange")
    static let searchResultsUpdated = Notification.Name("searchResultsUpdated")
    static let editTextRequested = Notification.Name("editTextRequested")
    static let editAnnotationRequested = Notification.Name("editAnnotationRequested")
    static let addFreeTextRequested = Notification.Name("addFreeTextRequested")
    static let addNoteRequested = Notification.Name("addNoteRequested")
    static let addStampRequested = Notification.Name("addStampRequested")
    static let addSignatureRequested = Notification.Name("addSignatureRequested")
    static let pageActionRequested = Notification.Name("pageActionRequested")
    static let pageChanged = Notification.Name("pageChanged")
    static let documentDidReplace = Notification.Name("documentDidReplace")
    static let documentWillChange = Notification.Name("documentWillChange")
}
