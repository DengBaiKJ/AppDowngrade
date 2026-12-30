import Foundation

@main
struct VersionHistoryTests {
    static func item(_ version: String, id: Int64, date: String = "2026-12-29 15:00:00") throws -> VersionItem {
        let data = try JSONSerialization.data(withJSONObject: ["bundle_version": version,
            "external_identifier": id, "created_at": date])
        return try JSONDecoder().decode(VersionItem.self, from: data)
    }

    static func testBrowsing() throws {
        let latest = try item("10.2", id: 5)
        let builds = try [latest, latest, item("09.07", id: 4),
                          item("9.7", id: 3, date: "2026-12-18T01:02:03Z"),
                          item("9.7.0", id: 2), item("", id: 1)]
        func result(_ query: String = "", installed: String = "9.7") -> VersionHistoryResult {
            VersionHistoryResult(versions: builds, query: query, installedVersion: installed)
        }

        let history = result()
        precondition(history.total == 5)
        precondition(history.groups.flatMap(\.versions).map(\.id) == [5, 4, 3, 2, 1])
        precondition(history.latestID == 5 && history.repeatedIDs == [4, 3])
        precondition(history.installedIDs == [4, 3])
        precondition(history.location?.id == 4 && history.location?.groupID == "9")
        precondition(result(installed: "10.2").installedIDs == [5])
        precondition(result(installed: " ").installedIDs.isEmpty)
        precondition(result(installed: "").location == nil)
        precondition(result(installed: "1.2").location == nil)
        precondition(VersionHistoryResult(versions: [], query: "").latestID == nil)

        let filtered = result(" 2026-12-18 ")
        precondition(filtered.versions.map(\.id) == [3])
        precondition(filtered.latestID == 5 && filtered.repeatedIDs == [4, 3])
        precondition(filtered.location?.id == 3 && filtered.location?.clearSearch == false)
        let noMatch = result("no matches")
        precondition(noMatch.versions.isEmpty && noMatch.location?.clearSearch == true)
        precondition(noMatch.location?.id == 4)

        var folds = VersionHistoryFolds()
        precondition(!folds.isCollapsed("9", query: ""))
        folds.toggle("9", query: "")
        folds.toggle("10", query: "")
        precondition(!folds.isCollapsed("9", query: filtered.query))
        folds.toggle("9", query: filtered.query)
        precondition(folds.isCollapsed("9", query: filtered.query))
        folds.reveal(filtered.location!, query: filtered.query)
        precondition(!folds.isCollapsed("9", query: filtered.query))
        precondition(folds.isCollapsed("9", query: ""))
        folds.toggle("9", query: filtered.query)
        folds.resetSearch()
        precondition(!folds.isCollapsed("9", query: "9.7"))
        folds.reveal(noMatch.location!, query: noMatch.query)
        precondition(!folds.isCollapsed("9", query: "") && folds.isCollapsed("10", query: ""))
    }

    static func main() throws {
        try testBrowsing()
        let versions = try ["10.0", "9.25", "9.2", "9.02.0", "9.1", "8.9", "beta", ""].enumerated()
            .map { try item($0.element, id: Int64($0.offset + 1)) }
        func result(_ query: String = "") -> VersionHistoryResult {
            VersionHistoryResult(versions: versions, query: query)
        }
        precondition(result().groups.map(\.title) == ["10.x", "9.x", "8.x", "其他版本"])
        precondition(result().versions == versions)
        precondition(result().groups.flatMap(\.versions) == versions)
        precondition(result("9.").versions.map(\.version) == ["9.25", "9.2", "9.02.0", "9.1"])
        precondition(result("2026-12").versions == versions)
        precondition(result("no matches").groups.isEmpty)
        precondition(result("beta").groups.map(\.title) == ["其他版本"])
        let majorVersions = try ["00010.1", "9.2", "10.9", "999999999999999999999999.1"].enumerated()
            .map { try item($0.element, id: Int64($0.offset + 100)) }
        let grouped = VersionHistoryResult(versions: majorVersions, query: "")
        precondition(grouped.groups.map(\.title) == ["999999999999999999999999.x", "10.x", "9.x"])
        precondition(grouped.groups[1].versions == [majorVersions[0], majorVersions[2]])
        precondition(versions[0].displayDate == "2026-12-29")
        precondition(HistoryLoadFeedback(URLError(.notConnectedToInternet)).title == "当前没有网络连接")
        precondition(HistoryLoadFeedback(URLError(.timedOut)).title == "读取历史版本超时")
        precondition(HistoryLoadFeedback(VersionError.noTrackID).title == "无法查询历史版本")
        precondition(HistoryLoadFeedback(VersionError.noHistory).title == "暂无历史版本记录")
        precondition(HistoryLoadFeedback(VersionError.badHTTP(503)).title == "版本接口返回异常")
        print("Version history tests passed")
    }
}
