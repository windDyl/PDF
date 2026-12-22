import Foundation
import PDFKit

/// 一步操作的历史快照
struct HistoryEntry {
    let data: Data
    let label: String
    let timestamp: Date

    init(data: Data, label: String, timestamp: Date = Date()) {
        self.data = data
        self.label = label
        self.timestamp = timestamp
    }
}

/// 独立可测试的撤销 / 重做历史管理器
final class HistoryManager {

    let maxCapacity: Int
    private(set) var undoStack: [HistoryEntry] = []
    private(set) var redoStack: [HistoryEntry] = []

    var onChange: ((Bool, Bool) -> Void)?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var lastUndoLabel: String? { undoStack.last?.label }
    var lastRedoLabel: String? { redoStack.last?.label }

    init(maxCapacity: Int = 100) {
        self.maxCapacity = max(1, maxCapacity)
    }

    func push(document: PDFDocument?, label: String) {
        guard let data = document?.dataRepresentation() else { return }
        push(data: data, label: label)
    }

    func push(data: Data, label: String) {
        undoStack.append(HistoryEntry(data: data, label: label))
        if undoStack.count > maxCapacity {
            undoStack.removeFirst(undoStack.count - maxCapacity)
        }
        redoStack.removeAll()
        onChange?(canUndo, canRedo)
    }

    /// 撤销一步，返回应恢复的文档数据
    func undo(currentDocument: PDFDocument?) -> Data? {
        guard let entry = undoStack.popLast() else { return nil }
        if let currentData = currentDocument?.dataRepresentation() {
            redoStack.append(HistoryEntry(data: currentData, label: entry.label))
        }
        onChange?(canUndo, canRedo)
        return entry.data
    }

    /// 重做一步，返回应恢复的文档数据
    func redo(currentDocument: PDFDocument?) -> Data? {
        guard let entry = redoStack.popLast() else { return nil }
        if let currentData = currentDocument?.dataRepresentation() {
            undoStack.append(HistoryEntry(data: currentData, label: entry.label))
        }
        onChange?(canUndo, canRedo)
        return entry.data
    }

    func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        onChange?(false, false)
    }
}
