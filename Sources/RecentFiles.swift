import AppKit

/// 最近打开的 PDF 记录（持久化到 UserDefaults，支持注入以便单元测试）
enum RecentFiles {
    static let key = "recentPDFs"
    static let maxCount = 12

    static func all(storage: UserDefaults = .standard) -> [URL] {
        let paths = storage.stringArray(forKey: key) ?? []
        return paths.compactMap { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func add(_ url: URL, storage: UserDefaults = .standard) {
        var paths = storage.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        if paths.count > maxCount { paths = Array(paths.prefix(maxCount)) }
        storage.set(paths, forKey: key)
    }

    static func clear(storage: UserDefaults = .standard) {
        storage.removeObject(forKey: key)
    }
}
