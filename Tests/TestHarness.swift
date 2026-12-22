import Foundation

/// 轻量级零依赖自动化测试与验收框架
final class TestHarness {
    static let shared = TestHarness()
    private init() {
        setbuf(stdout, nil)
    }

    struct Failure {
        let suite: String
        let test: String
        let message: String
        let file: String
        let line: Int
    }

    private var currentSuite = ""
    private var currentTest = ""
    private var totalTests = 0
    private var passedTests = 0
    private var currentTestFailed = false
    private var failures: [Failure] = []
    private let startTime = Date()

    func suite(_ name: String, body: () -> Void) {
        currentSuite = name
        print("\n📦 [Suite] \(name)")
        body()
    }

    func test(_ name: String, body: () throws -> Void) {
        currentTest = name
        currentTestFailed = false
        totalTests += 1
        do {
            try body()
        } catch {
            recordFailure("未捕获异常: \(error)", file: #file, line: #line)
        }
        if !currentTestFailed {
            passedTests += 1
            print("  ✅ \(name)")
        } else {
            print("  ❌ \(name)")
        }
    }

    func expect(_ condition: @autoclosure () -> Bool,
                _ message: String = "断言失败",
                file: String = #file,
                line: Int = #line) {
        if !condition() {
            recordFailure(message, file: file, line: line)
        }
    }

    func expectEqual<T: Equatable>(_ actual: T,
                                   _ expected: T,
                                   _ message: String = "",
                                   file: String = #file,
                                   line: Int = #line) {
        if actual != expected {
            let prefix = message.isEmpty ? "" : "\(message) — "
            recordFailure("\(prefix)期望 \(expected)，实际 \(actual)", file: file, line: line)
        }
    }

    func expectNotNil<T>(_ value: T?,
                         _ message: String = "期望非 nil",
                         file: String = #file,
                         line: Int = #line) {
        if value == nil {
            recordFailure(message, file: file, line: line)
        }
    }

    func expectApprox(_ actual: CGFloat,
                      _ expected: CGFloat,
                      eps: CGFloat = 1.0,
                      _ message: String = "",
                      file: String = #file,
                      line: Int = #line) {
        if abs(actual - expected) > eps {
            let prefix = message.isEmpty ? "" : "\(message) — "
            recordFailure("\(prefix)期望 \(expected)±\(eps)，实际 \(actual)", file: file, line: line)
        }
    }

    private func recordFailure(_ message: String, file: String, line: Int) {
        currentTestFailed = true
        let f = Failure(suite: currentSuite, test: currentTest, message: message,
                        file: (file as NSString).lastPathComponent, line: line)
        failures.append(f)
        print("     ↳ [FAIL] \(f.file):\(f.line) \(f.message)")
    }

    func printSummaryAndExit() -> Never {
        let elapsed = String(format: "%.2f", Date().timeIntervalSince(startTime))
        print("\n============================================================")
        print("PDF Studio 2.0 自动化 Mock 功能验收报告")
        print("总计用例: \(totalTests) | 通过: \(passedTests) | 失败: \(totalTests - passedTests) | 耗时: \(elapsed)s")
        print("============================================================")
        if !failures.isEmpty {
            print("\n失败详情：")
            for f in failures {
                print(" - [\(f.suite) :: \(f.test)] \(f.file):\(f.line) -> \(f.message)")
            }
            exit(1)
        }
        exit(0)
    }
}
