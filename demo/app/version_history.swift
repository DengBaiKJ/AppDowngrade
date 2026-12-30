import Foundation

struct VersionHistoryGroup: Identifiable {
    let major: String?
    let versions: [VersionItem]
    var id: String { major ?? "unknown" }
    var title: String { major.map { "\($0).x" } ?? "其他版本" }
}

struct VersionHistoryResult {
    struct Location {
        let id: VersionItem.ID
        let groupID: String
        let clearSearch: Bool
    }

    let query: String
    let total: Int
    let latestID: VersionItem.ID?
    let installedIDs: Set<VersionItem.ID>
    let repeatedIDs: Set<VersionItem.ID>
    let location: Location?
    let versions: [VersionItem]
    let groups: [VersionHistoryGroup]

    init(versions: [VersionItem], query: String, installedVersion: String = "") {
        // The service results arrive newest first. Keep one row per external ID,
        // but retain distinct builds even when their displayed versions match.
        var seen = Set<VersionItem.ID>()
        let all = versions.filter { seen.insert($0.id).inserted }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        total = all.count
        latestID = all.first?.id
        let byVersion = Dictionary(grouping: all) { Self.versionKey($0.version) }
        let key = Self.versionKey(installedVersion)
        let installed = key.isEmpty ? [] : byVersion[key] ?? []
        installedIDs = Set(installed.map(\.id))
        repeatedIDs = Set(byVersion.values.filter { $0.count > 1 }.flatMap { $0.map(\.id) })

        self.versions = query.isEmpty ? all : all.filter { $0.matches(query) }
        // Prefer a matching build in the current search, even if another build
        // for the same version appears earlier in the full history.
        let visible = query.isEmpty ? installed.first : installed.first { $0.matches(query) }
        location = (visible ?? installed.first).map {
            Location(id: $0.id, groupID: Self.majorVersion($0.version) ?? "unknown",
                     clearSearch: visible == nil)
        }
        let grouped = Dictionary(grouping: self.versions) { Self.majorVersion($0.version) ?? "unknown" }
        groups = grouped.keys.sorted {
            if $0 == "unknown" { return false }
            if $1 == "unknown" { return true }
            // Compare decimal strings without limiting the length of a major version.
            if $0.count != $1.count { return $0.count > $1.count }
            return $0 > $1
        }.map { VersionHistoryGroup(major: $0 == "unknown" ? nil : $0, versions: grouped[$0]!) }
    }

    private static func numericParts(_ value: String) -> [Substring]? {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        return parts
    }

    private static func decimal(_ part: Substring) -> String {
        let digits = part.drop(while: { $0 == "0" })
        return digits.isEmpty ? "0" : String(digits)
    }

    private static func versionKey(_ value: String) -> String {
        numericParts(value)?.map(decimal).joined(separator: ".")
            ?? value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func majorVersion(_ value: String) -> String? {
        numericParts(value)?.first.map(decimal)
    }
}

struct VersionHistoryFolds {
    private var collapsed = Set<String>()
    private var searchCollapsed = Set<String>()

    func isCollapsed(_ groupID: String, query: String) -> Bool {
        (query.isEmpty ? collapsed : searchCollapsed).contains(groupID)
    }

    mutating func resetSearch() {
        searchCollapsed.removeAll()
    }

    mutating func toggle(_ groupID: String, query: String) {
        if query.isEmpty {
            collapsed.formSymmetricDifference([groupID])
        } else {
            searchCollapsed.formSymmetricDifference([groupID])
        }
    }

    mutating func reveal(_ location: VersionHistoryResult.Location, query: String) {
        if location.clearSearch || query.isEmpty {
            collapsed.remove(location.groupID)
        } else {
            searchCollapsed.remove(location.groupID)
        }
    }
}

struct HistoryLoadFeedback {
    let title: String
    let message: String
    let details: String

    init(_ error: Error) {
        details = error.localizedDescription
        switch error {
        case let error as URLError:
            title = error.code == .notConnectedToInternet ? "当前没有网络连接" :
                (error.code == .timedOut ? "读取历史版本超时" : "无法连接版本服务")
            message = "检查网络后点右上角刷新。仍有问题时可导出日志反馈。"
        case VersionError.noTrackID:
            title = "无法查询历史版本"
            message = "此应用没有可用的 App Store 标识。可以返回选择其他应用。"
        case VersionError.noHistory:
            title = "暂无历史版本记录"
            message = "接口暂未提供此应用的历史记录，可稍后刷新或选择其他应用。"
        case VersionError.badHTTP:
            title = "版本接口返回异常"
            message = "请稍后刷新。具体响应可在原因详情和日志中查看。"
        default:
            title = "暂时无法读取历史版本"
            message = "可以重新刷新，或查看具体原因并导出日志反馈。"
        }
    }
}

struct VersionItem: Decodable, Identifiable, Hashable {
    let bundle_version: String
    let external_identifier: Int64
    let size: Int64?
    let created_at: String?

    var id: Int64 { external_identifier }
    var version: String { bundle_version }

    enum CodingKeys: String, CodingKey {
        case bundle_version, external_identifier, size, created_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundle_version = (try? c.decode(String.self, forKey: .bundle_version)) ?? ""
        if let v = try? c.decode(Int64.self, forKey: .external_identifier) {
            external_identifier = v
        } else if let s = try? c.decode(String.self, forKey: .external_identifier),
                  let v = Int64(s) {
            external_identifier = v
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .external_identifier,
                in: c,
                debugDescription: "missing external_identifier")
        }
        if let v = try? c.decode(Int64.self, forKey: .size) {
            size = v
        } else if let s = try? c.decode(String.self, forKey: .size),
                  let v = Int64(s) {
            size = v
        } else {
            size = nil
        }
        created_at = try? c.decode(String.self, forKey: .created_at)
    }
}

extension VersionItem {
    var displayDate: String {
        guard let date = created_at else { return "" }
        // Keep the service's calendar day, without guessing a time zone.
        let day = date.prefix { $0 != " " && $0 != "T" }
        return day.count == 10 ? String(day) : date
    }

    func matches(_ query: String) -> Bool {
        version.localizedStandardContains(query) || displayDate.contains(query)
    }
}


enum VersionError: LocalizedError {
    case badHTTP(Int)
    case noHistory
    case noTrackID
    case message(String)

    var errorDescription: String? {
        switch self {
        case .badHTTP(let code): return "版本接口返回 HTTP \(code)"
        case .noHistory: return "没有可用的历史版本"
        case .noTrackID: return "非 App Store 应用，无法获取历史版本"
        case .message(let text): return text
        }
    }
}

