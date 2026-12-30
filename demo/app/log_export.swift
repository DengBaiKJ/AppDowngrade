import Foundation
import Darwin

struct LogPreview {
    struct Entry: Identifiable {
        let id: Int
        let line: String

        var isError: Bool {
            let pattern = #"失败|出错|错误|异常|超时|\b(?:errors?|failed|failure|fatal|timeout|timed out|exception)\b"#
            return line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    struct TimeBlock: Identifiable {
        let id: Int
        let minute: String?
        var entries: [Entry]
    }

    private(set) var blocks: [TimeBlock] = []

    var copyText: String {
        blocks.flatMap(\.entries).map(\.line).joined(separator: "\n")
    }

    static func minute(in line: String) -> String? {
        let pattern = #"\[(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?\]"#
        guard let time = line.range(of: pattern, options: .regularExpression) else { return nil }
        return String(line[time].dropFirst().prefix(5))
    }

    init(lines: [String], query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var minute: String?
        var start = 0
        for (index, line) in lines.enumerated() {
            // Resolve continuation lines before filtering out a timestamped entry.
            if let time = Self.minute(in: line), time != minute {
                start = index
                minute = time
            }
            guard query.isEmpty || line.localizedCaseInsensitiveContains(query) else { continue }
            if blocks.last?.id != start {
                blocks.append(TimeBlock(id: start, minute: minute, entries: []))
            }
            blocks[blocks.count - 1].entries.append(Entry(id: index, line: line))
        }
    }
}

struct LogEnvironment: Sendable {
    let appVersion: String
    let deviceModel: String
    let systemVersion: String

    static var current: Self {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "未知"
        let build = info["CFBundleVersion"] as? String ?? "未知"
        var system = utsname()
        let result = uname(&system)
        let model = result == 0 ? withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        } : "未知"
        return Self(appVersion: "\(version) (\(build))", deviceModel: model,
                    systemVersion: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    func header(at date: Date) -> String {
        """
        AppDowngrade 诊断日志
        导出时间  \(ISO8601DateFormatter().string(from: date))
        应用版本  \(appVersion)
        设备标识  \(deviceModel)
        系统版本  \(systemVersion)
        保留范围  当前日志及上一份，每份最多 2 MiB

        """ + "\n"
    }
}

enum RotatingLogFile {
    static func previousURL(for url: URL) -> URL { url.appendingPathExtension("previous") }

    static func clear(at url: URL) throws {
        let files = FileManager.default
        // Validate both paths before removing either. Never recursively remove a directory.
        let logs = try [previousURL(for: url), url].filter { file in
            do {
                let attributes = try files.attributesOfItem(atPath: file.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                return true
            } catch CocoaError.fileReadNoSuchFile {
                return false
            }
        }
        for file in logs { try files.removeItem(at: file) }
    }

    static func tail(of url: URL, limit: Int) throws -> Data {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return Data() }
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { return Data() }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let count = try handle.seekToEnd()
        let offset = count > UInt64(limit) ? count - UInt64(limit) : 0
        try handle.seek(toOffset: offset)
        var data = try handle.read(upToCount: limit) ?? Data()
        if offset > 0, let newline = data.firstIndex(of: 10), data.index(after: newline) < data.endIndex {
            data = Data(data.suffix(from: data.index(after: newline)))
        } else if offset > 0 {
            // The retained range starts inside a long UTF-8 line.
            while !data.isEmpty && (data.first! & 0xC0) == 0x80 { data.removeFirst() }
        }
        return data
    }

    // Called on AppLogFile.queue, shared with snapshot creation.
    static func append(_ line: String, to url: URL, limit: Int = AppLogFile.fileLimit) throws {
        precondition(limit >= 128)
        let files = FileManager.default
        var data = Data((line + "\n").utf8)
        if data.count > limit {
            let note = Data("\n[单条日志过长，已截断]\n".utf8)
            var head = Data(data.prefix(limit - note.count))
            while String(data: head, encoding: .utf8) == nil { head.removeLast() }
            data = head + note
        }
        if files.fileExists(atPath: url.path) {
            let attributes = try files.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            var size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            if size > limit {
                let retained = try tail(of: url, limit: limit)
                try retained.write(to: url, options: .atomic)
                size = retained.count
            }
            if size + data.count > limit {
                let previous = previousURL(for: url)
                if files.fileExists(atPath: previous.path) { try files.removeItem(at: previous) }
                try files.moveItem(at: url, to: previous)
            }
        }
        if files.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: url, options: .atomic)
        }
    }
}

enum AppLogFile {
    static let previewLimit = 500
    static let fileLimit = 2 * 1024 * 1024
    // Use the same queue for writes and exports so that a copy includes pending writes.
    static let queue = DispatchQueue(label: "com.yg.appdowngrade.log")
    static var url: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("appdowngrade.log")
    }

    static func append(_ line: String, preview: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            // Enqueue both preview and clear callbacks in file-operation order.
            // A slow main thread must not block the on-disk log.
            DispatchQueue.main.async { preview() }
            guard let url else { return }
            do {
                try RotatingLogFile.append(line, to: url)
            } catch {
                NSLog("AppDowngrade 日志保存失败 %@", error.localizedDescription)
            }
        }
    }

    static func clear(completion: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        queue.async {
            let result = Result {
                guard let url else { throw CocoaError(.fileNoSuchFile) }
                try RotatingLogFile.clear(at: url)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

// Keep the share sheet's file independent of later writes to the live log.
final class LogSnapshot: Identifiable, Sendable {
    let url: URL

    static func prepare(source: URL? = AppLogFile.url, recent: [String]? = nil,
                        environment: LogEnvironment = .current) async throws -> LogSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            AppLogFile.queue.async {
                continuation.resume(with: Result {
                    try LogSnapshot(source: source, recent: recent, environment: environment)
                })
            }
        }
    }

    private init(source: URL?, recent: [String]?, environment: LogEnvironment) throws {
        let files = FileManager.default
        let prefix = recent == nil ? "AppDowngrade" : "AppDowngrade-recent"
        let destination = files.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8)).txt")
        var body = Data()
        if let recent {
            guard !recent.isEmpty else { throw ExportError.empty }
            body = Data((recent.suffix(AppLogFile.previewLimit).joined(separator: "\n") + "\n").utf8)
            if body.count > AppLogFile.fileLimit {
                body = Data(body.suffix(AppLogFile.fileLimit))
                while !body.isEmpty && (body.first! & 0xC0) == 0x80 { body.removeFirst() }
            }
        } else {
            guard let source else { throw ExportError.empty }
            body = try RotatingLogFile.tail(of: RotatingLogFile.previousURL(for: source), limit: AppLogFile.fileLimit)
            let current = try RotatingLogFile.tail(of: source, limit: AppLogFile.fileLimit)
            if !body.isEmpty && !current.isEmpty && body.last != 10 {
                body.append(10)
            }
            body += current
            guard !body.isEmpty else { throw ExportError.empty }
        }
        try (Data(environment.header(at: Date()).utf8) + body).write(to: destination, options: .atomic)
        url = destination
    }

    func removeTemporaryFile() {
        try? FileManager.default.removeItem(at: url)
    }

    deinit {
        removeTemporaryFile()
    }

    enum ExportError: LocalizedError {
        case empty
        var errorDescription: String? { "未找到已保存的日志。" }
    }
}
