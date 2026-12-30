// From demo/: swiftc app/app_list.swift tests/app_list_tests.swift -o /tmp/app_list_tests && /tmp/app_list_tests
import Foundation

@main
struct AppListTests {
    static func app(_ name: String, _ id: String, track: Int64 = 7) -> InstalledApp {
        InstalledApp(bundleID: id, name: name, version: "1.2", build: "42",
                     applicationType: "", trackID: track)
    }

    static func testFeedback() {
        var feedback = AppListFeedback()
        func status(ready: Bool = false, busy: Bool = false,
                    reading: Bool = false, error: String? = nil) -> AppListFeedback.Status {
            feedback.status(ready: ready, busy: busy, reading: reading, listError: error)
        }
        precondition(status() == .quiet)
        let first = feedback.beginPreparation()
        precondition(status(busy: true, error: "上次列表错误") == .quiet)
        precondition(status() == .quiet)
        feedback.finishPreparation(first, succeeded: false, message: "  首次失败  ")
        precondition(status(error: "上次列表错误") == .deviceFailure("首次失败"))
        let retry = feedback.beginPreparation()
        precondition(status() == .quiet)
        feedback.finishPreparation(first, succeeded: false, message: "过期回调")
        precondition(status() == .quiet)
        feedback.finishPreparation(retry, succeeded: true, message: nil)
        precondition(status(ready: true, reading: true, error: "上次错误") == .reading)
        precondition(status(ready: true) == .ready)
        precondition(status(ready: true, error: "读取失败") == .listFailure("读取失败"))

        let previous = feedback.beginPreparation()
        feedback = AppListFeedback()
        feedback.finishPreparation(previous, succeeded: false, message: "上次前台失败")
        precondition(status() == .quiet)
        let current = feedback.beginPreparation()
        feedback.finishPreparation(current, succeeded: false, message: " ")
        precondition(status() == .deviceFailure("设备准备失败"))
        feedback = AppListFeedback()
        precondition(status() == .quiet)
    }

    static func testStoreSearch() throws {
        precondition(StoreRegion.automatic.countries == ["CN", "US"])
        for region in StoreRegion.allCases where region != .automatic {
            precondition(region.countries == [region.rawValue])
        }
        var recent = RecentStoreSearches()
        recent.record("  ")
        recent.record(String(repeating: "A", count: 121))
        precondition(recent.terms.isEmpty)
        recent.record("  QQ  音乐  ")
        recent.record("微信")
        recent.record("qq\n音乐")
        precondition(recent.terms == ["qq 音乐", "微信"])
        for number in 1...9 { recent.record("搜索 \(number)") }
        precondition(recent.terms == (2...9).reversed().map { "搜索 \($0)" })
        precondition(RecentStoreSearches(rawValue: recent.rawValue) == recent)
        precondition(RecentStoreSearches(rawValue: "").terms.isEmpty)

        let sample = """
        {"results":[
            {"trackId":45,"bundleId":"com.example.one","trackName":"一","artistName":" 开发者 ","sellerName":"公司"},
            {"trackId":46,"bundleId":"com.example.two","trackName":"二","artistName":" ","sellerName":"另一个公司"},
            {"trackId":47,"bundleId":"com.example.three","trackName":"三"}
        ]}
        """
        let response = try JSONDecoder().decode(StoreSearchResponse.self, from: Data(sample.utf8))
        guard let items = response.results, items.count == 3 else { fatalError("Missing store results") }
        precondition(items.map(\.developer) == ["开发者", "另一个公司", "暂无开发者信息"])
        let installed = [app("第一", "com.example.one", track: 1), app("第二", "foo", track: 46)]
        precondition(items[0].installed(in: installed) == installed[0])
        precondition(items[1].installed(in: installed) == installed[1])
        precondition(items[2].installed(in: installed) == nil)
    }

    static func main() async throws {
        try testStoreSearch()
        testFeedback()
        let store = [
            app("微信", "com.tencent.xin"),
            app("哔哩哔哩", "tv.danmaku.bilianime"),
            app("高德地图", "com.autonavi.amap"),
            app("QQ音乐", "com.example.music"),
            app("中国银行", "com.example.bank"),
            app("网易云音乐", "com.example.cloud"),
            app("App Store", "com.apple.AppStore", track: 0),
            app("本地应用", "com.example.local", track: 0)
        ]
        for system in [false, true] {
            for sideload in [false, true] {
                let visible = store.filter { $0.isVisible(showSystemApps: system, showSideloaded: sideload) }
                precondition(visible.count == 6 + (system ? 1 : 0) + (sideload ? 1 : 0))
                precondition(visible.contains(store[6]) == system && visible.contains(store[7]) == sideload)
            }
        }
        var favorites = AppFavorites()
        let initial = AppSearchIndex()
        precondition(!initial.isReady(for: store))
        precondition(initial.results(in: store, query: "微信", favorites: favorites) == [store[0]])
        guard let index = await initial.updated(for: store) else { fatalError("Cancelled") }
        precondition(index.isReady(for: store))
        func results(_ query: String) -> [InstalledApp] {
            index.results(in: store, query: query, favorites: favorites)
        }
        for (input, n) in [("微信", 0), (" WX ", 0), ("Weixin", 0), ("TENCENT.XIN", 0),
                           ("blbl", 1), ("bilibili", 1), ("gddt", 2), ("gaodeditu", 2),
                           ("qqyy", 3), ("QQyinyue", 3), ("zgyh", 4), ("wyyyy", 5)] {
            precondition(results(input) == [store[n]], "Unexpected matches for \(input)")
        }
        precondition(results("  ") == store && results("不存在的应用").isEmpty)
        precondition(results("音乐") == [store[3], store[5]])
        favorites.toggle(store[5].id)
        favorites.toggle(store[1].id)
        favorites.toggle("no.longer.installed")
        precondition(AppFavorites(rawValue: favorites.rawValue) == favorites)
        let all = results("")
        precondition(all.count == store.count && Set(all) == Set(store))
        precondition(Array(all.prefix(2)) == [store[1], store[5]])
        precondition(results("音乐") == [store[5], store[3]])
        precondition(index.results(in: [store[3]], query: "", favorites: favorites) == [store[3]])
        favorites.toggle(store[5].id)
        precondition(results("音乐") == [store[3], store[5]])
        let renamed = app("测试工具", store[1].id)
        precondition(!index.isReady(for: [renamed]))
        guard let updated = await index.updated(for: [renamed]) else { fatalError("Cancelled") }
        precondition(updated.isReady(for: [renamed]) && !updated.isReady(for: store))
        precondition(updated.results(in: [renamed], query: "csgj", favorites: favorites) == [renamed])
        precondition(updated.results(in: [renamed], query: "blbl", favorites: favorites).isEmpty)
        let oldCache = #"{"bundleID":"com.tencent.xin","name":"微信","version":"1.2","build":"42","applicationType":"","trackID":7}"#
        let cached = try JSONDecoder().decode(InstalledApp.self, from: Data(oldCache.utf8))
        precondition(cached == store[0])
        print("App list tests passed")
    }
}
