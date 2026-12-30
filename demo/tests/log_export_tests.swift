// From demo/: swiftc app/log_export.swift tests/log_export_tests.swift -o /tmp/log_export_tests && /tmp/log_export_tests
import Foundation

@main
struct LogExportTests {
    private static func checkPreview() {
        let lines = [
            "开始", "SAMPLE[23:59:58] 已打开", "[23:59:59.500] 保存失败",
            "[00:00:01] 新任务", "Sample: TIMEOUT", "Sample: TIMEOUT", "[23:59:59] 结束"
        ]
        let all = LogPreview(lines: lines, query: " ")
        precondition(all.blocks.map(\.minute) == [nil, "23:59", "00:00", "23:59"])
        precondition(all.blocks.map(\.id) == [0, 1, 3, 6])
        precondition(all.blocks.flatMap(\.entries).map(\.isError) == [false, false, true, false, true, true, false])
        precondition(all.copyText == lines.joined(separator: "\n"))
        let results = LogPreview(lines: lines, query: " timeout ")
        precondition(results.blocks.map(\.minute) == ["00:00"])
        precondition(results.blocks.flatMap(\.entries).map(\.id) == [4, 5])
        precondition(results.copyText == "Sample: TIMEOUT\nSample: TIMEOUT")
        precondition(LogPreview(lines: lines, query: "保存").copyText == lines[2])
        precondition(LogPreview(lines: lines, query: "暂无匹配").blocks.isEmpty)
        precondition(LogPreview(lines: [], query: "").copyText.isEmpty)
        precondition(LogPreview.minute(in: "[25:00:00]") == nil)
        precondition(LogPreview.minute(in: "[12:62:00]") == nil)
    }

    private static func expectEmpty(_ source: URL?, recent: [String]? = nil) async throws {
        do {
            _ = try await LogSnapshot.prepare(source: source, recent: recent)
            preconditionFailure("Empty input produced a shareable file")
        } catch LogSnapshot.ExportError.empty {}
    }

    static func main() async throws {
        checkPreview()
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }

        let source = directory.appendingPathComponent("sample.log")
        try await expectEmpty(nil)
        try await expectEmpty(source)
        precondition(!files.fileExists(atPath: source.path))
        try await expectEmpty(directory)
        try await expectEmpty(nil, recent: [])
        try Data().write(to: source)
        try await expectEmpty(source)

        // Reuse the same URL after an empty read. Its cached file size may be stale.
        let lines = (1...801).map { "测试记录 \($0)" }
        let original = Data((lines.joined(separator: "\n") + "\n").utf8)
        try original.write(to: source)
        let environment = LogEnvironment(appVersion: "1.2 (3)", deviceModel: "iPhone-Test", systemVersion: "iOS-Test")
        var snapshot: LogSnapshot? = try await LogSnapshot.prepare(source: source, environment: environment)
        let url = snapshot!.url
        precondition(url != source && url.pathExtension == "txt")

        let newer = original + Data("下一条\n".utf8)
        try newer.write(to: source)
        let second = try await LogSnapshot.prepare(source: source)
        let firstBytes = try Data(contentsOf: url)
        let secondBytes = try Data(contentsOf: second.url)
        precondition(second.url != url && firstBytes.suffix(original.count) == original && secondBytes.suffix(newer.count) == newer)
        let header = String(decoding: firstBytes, as: UTF8.self)
        precondition(header.contains("应用版本") && header.contains("设备标识") && header.contains("系统版本"))
        precondition(header.contains("1.2 (3)") && header.contains("iPhone-Test") && header.contains("iOS-Test"))
        second.removeTemporaryFile()
        precondition(!files.fileExists(atPath: second.url.path))
        snapshot = nil
        precondition(!files.fileExists(atPath: url.path))
        let remaining = try Data(contentsOf: source)
        precondition(remaining == newer)

        let recent = Array(lines.suffix(AppLogFile.previewLimit))
        let fallback = try await LogSnapshot.prepare(source: nil, recent: recent)
        let text = try String(contentsOf: fallback.url, encoding: .utf8)
        precondition(text.hasSuffix(recent.joined(separator: "\n") + "\n"))
        precondition(text.components(separatedBy: "测试记录 ").count - 1 == 500)

        let rolling = directory.appendingPathComponent("rolling.log")
        for index in 1...50 {
            try RotatingLogFile.append("记录 \(index) " + String(repeating: "字", count: 10), to: rolling, limit: 128)
        }
        let previous = RotatingLogFile.previousURL(for: rolling)
        for file in [rolling, previous] {
            let data = try Data(contentsOf: file)
            precondition(data.count <= 128 && String(data: data, encoding: .utf8) != nil)
        }
        let rotated = try await LogSnapshot.prepare(source: rolling)
        let rotatedText = try String(contentsOf: rotated.url, encoding: .utf8)
        precondition(rotatedText.contains("记录 50 ") && !rotatedText.contains("记录 1 "))
        let previousOnly = directory.appendingPathComponent("old-only.log")
        try Data("上一份日志\n".utf8).write(to: RotatingLogFile.previousURL(for: previousOnly))
        let old = try await LogSnapshot.prepare(source: previousOnly)
        let oldText = try String(contentsOf: old.url, encoding: .utf8)
        precondition(oldText.hasSuffix("上一份日志\n"))

        try RotatingLogFile.clear(at: previousOnly)
        try await expectEmpty(previousOnly)
        try RotatingLogFile.clear(at: rolling)
        try RotatingLogFile.clear(at: rolling)
        try await expectEmpty(rolling)
        let sharedCopy = try String(contentsOf: rotated.url, encoding: .utf8)
        precondition(sharedCopy == rotatedText)
        try RotatingLogFile.append("清空后新增", to: rolling)
        let afterClear = try await LogSnapshot.prepare(source: rolling)
        let afterClearText = try String(contentsOf: afterClear.url, encoding: .utf8)
        precondition(afterClearText.hasSuffix("清空后新增\n") && !afterClearText.contains("记录 50 "))

        let folder = directory.appendingPathComponent("not-a-log", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let untouched = RotatingLogFile.previousURL(for: folder)
        try Data("保留".utf8).write(to: untouched)
        do {
            try RotatingLogFile.clear(at: folder)
            preconditionFailure("A directory can't be cleared as a log")
        } catch CocoaError.fileWriteInvalidFileName {}
        precondition(files.fileExists(atPath: folder.path) && files.fileExists(atPath: untouched.path))

        // Existing oversized logs and very long Unicode messages are bounded too.
        try Data(String(repeating: "旧", count: 900).utf8).write(to: rolling)
        try RotatingLogFile.append("末条\n", to: rolling, limit: 128)
        try RotatingLogFile.append(String(repeating: "👨‍👩‍👧‍👦", count: 90), to: rolling, limit: 128)
        for file in [rolling, previous] {
            let data = try Data(contentsOf: file)
            precondition(data.count <= 128 && String(data: data, encoding: .utf8) != nil)
        }
        let large = directory.appendingPathComponent("legacy.log")
        try Data(String(repeating: "测试\n", count: 600_000).utf8).write(to: large)
        let largeExport = try await LogSnapshot.prepare(source: large)
        let largeSize = try Data(contentsOf: largeExport.url).count
        precondition(largeSize <= AppLogFile.fileLimit + 2048)
        let largeRecent = try await LogSnapshot.prepare(source: nil, recent: [String(repeating: "测试", count: 600_000)])
        let largeRecentData = try Data(contentsOf: largeRecent.url)
        precondition(largeRecentData.count <= AppLogFile.fileLimit + 2048)
        precondition(String(data: largeRecentData, encoding: .utf8) != nil)
        print("Log export tests passed")
    }
}
