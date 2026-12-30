import SwiftUI
import UIKit
import ObjectiveC
import Darwin

struct HistoryResponse: Decodable {
    let code: Int?
    let msg: String?
    let total: Int?
    let data: [VersionItem]?
}

struct LookupResponse: Decodable {
    let results: [LookupResult]?
}

struct LookupResult: Decodable {
    let trackId: Int64?
    let artworkUrl100: String?
    let artistName: String?
    let sellerName: String?
}

private struct IconRequest: Equatable {
    let visible: [InstalledApp]
    let reload: Int
}

private let dgChannelURL = URL(string: "https://t.me/fadianios")!
private let dgQQGroupURL = URL(string:
    "https://qun.qq.com/universal-share/share?ac=1"
    + "&authKey=NDmSh4IzivW7xuI12VZz%2F382x8cuO8K3HaS%2FS3VWRgjwCF6p%2BFBPM9g%2B0zPQc6dd"
    + "&busi_data=eyJncm91cENvZGUiOiIxMTIxMzEyNDQ4IiwidG9rZW4iOiJydEUyYWVPdmtaN0FmaGIwWHdVM0lvL0QrWVdKRUhmS3pPeHdIYk0wbEZ5MUZGWm5Gc3NZbzcwV0NtTjBnbkhDIiwidWluIjoiMzUzMDgxOTg5In0%3D"
    + "&data=zZngQdb7I-MLIFx9edpFnlDdNuBgG-tw7lOhkncsSxYeHlSciZGxovGFk8qAZpThlpLuCyKUvFG48YvQ0-fpGQ"
    + "&svctype=4"
    + "&tempid=h5_group_info"
)!

private struct WelcomeNotice: ViewModifier {
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("DGShowWelcomeNotice") private var showWelcome = true
    @State private var pendingLink: URL?
    @State private var linkFailed = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showWelcome, onDismiss: openPendingLink) {
                ScrollView {
                    VStack(spacing: 16) {
                        Image("WelcomeAppIcon")
                            .resizable()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(spacing: 8) {
                            Text("欢迎使用软件降级")
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("本应用全程由 DeepSeek 提供技术支持。\n完全免费，主打为爱发电。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        VStack(spacing: 0) {
                            communityLink("加入频道", asset: "SettingsTelegram", url: dgChannelURL,
                                          hint: "打开「为爱发电」Telegram 频道")
                            Divider().padding(.leading, 56)
                            communityLink("加入群聊", asset: "SettingsQQ", url: dgQQGroupURL,
                                          hint: "打开 QQ 群邀请")
                        }
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Button {
                        showWelcome = false
                    } label: {
                        Text("不再提醒").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .systemGroupedBackground))
                }
                .presentationBackground(Color(uiColor: .systemGroupedBackground))
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .alert("无法打开链接", isPresented: $linkFailed) {
                Button("好", role: .cancel) {}
            } message: {
                Text("请稍后在「设置」的「关于我们」中重试。")
            }
    }

    private func communityLink(_ title: LocalizedStringKey, asset: String, url: URL,
                               hint: LocalizedStringKey) -> some View {
        Button {
            pendingLink = url
            showWelcome = false
        } label: {
            HStack(spacing: 12) {
                Image(asset).renderingMode(.original).resizable()
                    .frame(width: 29, height: 29)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(title).foregroundStyle(Color.primary)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 50)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .accessibilityHint(Text(hint))
    }

    private func openPendingLink() {
        guard let url = pendingLink else { return }
        pendingLink = nil
        openURL(url) { linkFailed = !$0 }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var apps: [InstalledApp] = []
    @State private var receivedLiveList = false
    @State private var searchText = ""
    @State private var loadingApps = false
    @State private var appsError: String?
    @State private var listFeedback = AppListFeedback()
    @State private var kernelReady = false
    @State private var kernelBusy = false
    @State private var kernelMessage = "准备自动初始化…"
    @State private var logs: [String] = []
    @State private var selectedApp: InstalledApp?
    @State private var returnToDesktopOnDismiss = false
    @State private var showSettings = false
    @State private var showStoreSearch = false
    @AppStorage("DGRecentStoreSearches") private var recentStoreSearches = RecentStoreSearches()
    @State private var unsafeKernelAlert = false
    @AppStorage("DGShowSystemApps") private var showSystemApps = false
    @AppStorage("DGShowSideloaded") private var showSideloaded = false
    @AppStorage("DGFavoriteBundleIDs") private var favorites = AppFavorites()
    @State private var searchIndex = AppSearchIndex()
    @AppStorage("DGIconRetryScheduleV4") private var iconRetries = IconRetrySchedule()
    @State private var icons: [String: UIImage] = [:]
    @State private var iconReload = 0
    @State private var iconsLoading = false

    private var visibleApps: [InstalledApp] {
        let system = showSystemApps
        let sideloaded = showSideloaded
        return apps.filter { $0.isVisible(showSystemApps: system, showSideloaded: sideloaded) }
    }

    private func appList(_ visible: [InstalledApp]) -> some View {
        let status = listFeedback.status(ready: kernelReady, busy: kernelBusy,
                                         reading: loadingApps, listError: appsError)
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = searchIndex.results(in: visible, query: query, favorites: favorites)
        // The search index preserves the order within each group and returns favorites first.
        let favoriteIDs = favorites.ids
        let pinned = matches.prefix { favoriteIDs.contains($0.id) }
        let remaining = matches.dropFirst(pinned.count)
        let indexing = !query.isEmpty && matches.isEmpty && !searchIndex.isReady(for: visible)
        return List {
            if case .listFailure(let reason) = status {
                AppIssueView(title: "无法更新应用列表",
                             message: "下拉可重新读取。已有列表可能来自上次缓存。",
                             details: reason, logs: $logs)
            } else if case .deviceFailure(let reason) = status {
                AppIssueView(title: "设备暂未就绪",
                             message: "查看具体原因，或导出日志用于反馈。",
                             details: reason, logs: $logs)
            }
            Section {
                if !pinned.isEmpty {
                    ForEach(pinned) { app in appRow(app) }
                } else if !remaining.isEmpty {
                    ForEach(remaining) { app in appRow(app) }
                } else if indexing {
                    ProgressView("正在准备拼音搜索…")
                        .frame(maxWidth: .infinity)
                } else if !query.isEmpty && status != .reading {
                    ContentUnavailableView {
                        Label("本机没有匹配的应用", systemImage: "magnifyingglass")
                    } actions: {
                        Button("在 App Store 中搜索") { showStoreSearch = true }
                    }
                } else if status == .ready || (status == .quiet && !apps.isEmpty) {
                    if !apps.isEmpty {
                        ContentUnavailableView {
                            Label("当前筛选下没有应用", systemImage: "line.3.horizontal.decrease.circle")
                        } actions: {
                            Button("调整筛选") { showSettings = true }
                        }
                    } else {
                        ContentUnavailableView("暂无应用", systemImage: "square.grid.2x2",
                                               description: Text("下拉刷新应用列表。"))
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    if !pinned.isEmpty {
                        Text("我的收藏 · \(pinned.count)")
                    } else if status == .reading {
                        Text("正在读取应用…")
                    }
                    if status == .reading {
                        ProgressView().controlSize(.small)
                    }
                    Spacer(minLength: 4)
                    if !query.isEmpty && !indexing {
                        Text("\(matches.count) / \(visible.count)").monospacedDigit()
                            .accessibilityLabel("匹配 \(matches.count) 个，共 \(visible.count) 个应用")
                    } else if !visible.isEmpty {
                        Text("共 \(visible.count) 个应用").monospacedDigit()
                    }
                }
                .textCase(nil)
            }
            if !pinned.isEmpty && !remaining.isEmpty {
                Section("其他应用") {
                    ForEach(remaining) { app in appRow(app) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(18)
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .task(id: apps) {
            if let updated = await searchIndex.updated(for: apps), !Task.isCancelled {
                searchIndex = updated
            }
        }
    }

    private func appRow(_ app: InstalledApp) -> some View {
        let pinned = favorites.ids.contains(app.id)
        let title = pinned ? "取消收藏" : "收藏置顶"
        let favoriteButton = Button {
            favorites.toggle(app.id)
        } label: {
            Label(title, systemImage: pinned ? "star.slash" : "star")
        }
        return Button {
            selectedApp = app
        } label: {
            InstalledAppRow(app: app,
                            icon: icons[app.bundleID],
                            pinned: pinned)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16))
        .contextMenu {
            favoriteButton
            Button {
                UIPasteboard.general.string = app.bundleID
            } label: {
                Label("复制 Bundle ID  \(app.bundleID)", systemImage: "doc.on.doc")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            favoriteButton.tint(.orange)
        }
        .accessibilityHint("查看历史版本")
        .accessibilityAction(named: Text(title)) { favorites.toggle(app.id) }
    }

    var body: some View {
        let request = IconRequest(visible: visibleApps, reload: iconReload)
        NavigationStack {
            VStack(spacing: 0) {
                Picker("搜索范围", selection: $showStoreSearch) {
                    Text("本机应用").tag(false)
                    Text("App Store").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)

                if showStoreSearch {
                    StoreSearchView(query: $searchText, recent: $recentStoreSearches,
                                    installedApps: apps, icons: icons,
                                    appendLog: appendLog, logs: $logs,
                                    onSubmitted: {
                                        returnToDesktopOnDismiss = scenePhase == .active
                                    }, onDismiss: versionSheetDismissed)
                } else {
                    appList(request.visible)
                        .refreshable {
                            await refreshApps()
                            prepareIcons()
                        }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("软件降级")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: showStoreSearch ? "搜索 App Store 应用" : "名称、拼音或 Bundle ID")
            .onSubmit(of: .search) {
                if showStoreSearch { recentStoreSearches.record(searchText) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                }
            }
            .sheet(item: $selectedApp, onDismiss: versionSheetDismissed) { app in
                AppVersionsView(app: app,
                                icon: icons[app.bundleID],
                                initialTrackID: app.trackID,
                                appendLog: appendLog,
                                logs: $logs,
                                onSubmitted: {
                                    returnToDesktopOnDismiss = scenePhase == .active
                                })
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(
                    showSystemApps: $showSystemApps,
                    showSideloaded: $showSideloaded,
                    kernelReady: kernelReady,
                    kernelMessage: kernelMessage,
                    kernelBusy: kernelBusy,
                    logs: $logs,
                    onRetryKernel: { initializeKernel() },
                    onRemoteCall: { testRemoteCall() },
                    onKernelcacheImported: {
                        appendLog("kernelcache imported for this device/build")
                        if !DGKernelIsReady() && !kernelBusy {
                            initializeKernel()
                        }
                    })
            }
            .task { await restoreAppsCache() }
            .task(id: apps) {
                guard receivedLiveList else { return }
                do {
                    try await AppListCache.shared.saveApps(apps)
                } catch is CancellationError {
                    return
                } catch {
                    appendLog("列表缓存写入失败：\(error.localizedDescription)")
                }
            }
            .task(id: request) { await runIconBatch(request.visible) }
            .onAppear {
                refreshKernelStatus()
                autoStartIfNeeded()
                logKernel("launch uptime=\(Int(ProcessInfo.processInfo.systemUptime))s ready=\(DGKernelIsReady())")
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    refreshKernelStatus()
                    if DGWorkerOperationQuarantined() {
                        // A RemoteCall was interrupted earlier (e.g. the app
                        // was locked or backgrounded mid-TRO). The SpringBoard
                        // thread state is unsafe and only a reboot clears it.
                        unsafeKernelAlert = true
                        logKernel("foreground: worker quarantined; reboot required")
                    } else {
                        autoStartIfNeeded()
                        logKernel("foreground ready=\(DGKernelIsReady())")
                        prepareIcons()
                    }
                } else if phase == .inactive {
                    logKernel(DGWorkerOperationActive()
                        ? "scene inactive (RemoteCall active)"
                        : "scene inactive")
                } else if phase == .background {
                    listFeedback = AppListFeedback()
                    returnToDesktopOnDismiss = false
                    logKernel(DGWorkerOperationActive()
                        ? "background during RemoteCall: holding background task"
                        : "background: releasing kernel session")
                    DGKernelDeinit { ok, _ in
                        DispatchQueue.main.async {
                            kernelReady = false
                            kernelMessage = ok
                                ? "后台释放内核会话；返回时自动初始化"
                                : "内核清理失败；返回时重试"
                            logKernel("krw_deinit ok=\(ok ? "YES" : "NO")")
                            if !ok && DGWorkerOperationQuarantined() {
                                unsafeKernelAlert = true
                            }
                        }
                    }
                }
            }
        }
        .modifier(WelcomeNotice())
        .alert("内核状态异常，请重启设备", isPresented: $unsafeKernelAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("上一次 RemoteCall 被中断，SpringBoard 的线程状态未能恢复。请重启设备后再试；重启前请不要继续操作。")
        }
    }

    private func restoreAppsCache() async {
        guard apps.isEmpty, !receivedLiveList else { return }
        do {
            let cached = try await AppListCache.shared.loadApps()
            // A completed refresh, even an empty one, takes precedence over disk.
            guard !Task.isCancelled, !receivedLiveList, apps.isEmpty else { return }
            if !cached.isEmpty { apps = cached }
        } catch is CancellationError {
            return
        } catch {
            appendLog("列表缓存读取失败：\(error.localizedDescription)")
        }
    }

    private func appendLog(_ line: String) {
        guard !line.isEmpty else { return }
        let recordedAt = Date()
        AppLogFile.append(line) {
            if LogPreview.minute(in: line) == nil {
                logs.append("[\(Self.logTimeFormatter.string(from: recordedAt))] \(line)")
            } else {
                logs.append(line)
            }
            if logs.count > AppLogFile.previewLimit {
                logs.removeFirst(logs.count - AppLogFile.previewLimit)
            }
        }
    }

    private static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private func logKernel(_ message: String) {
        appendLog("KERNEL[\(Self.logTimeFormatter.string(from: Date()))] \(message)")
    }

    private func refreshKernelStatus() {
        kernelReady = DGKernelIsReady()
        if kernelReady &&
            (kernelMessage == "未初始化" ||
             kernelMessage == "准备自动初始化…" ||
             kernelMessage.hasPrefix("后台")) {
            kernelMessage = "Kernel ready"
        } else if !kernelReady && kernelBusy == false {
            if kernelMessage == "未初始化" || kernelMessage.hasPrefix("后台") {
                kernelMessage = "准备自动初始化…"
            }
        }
    }

    private func autoStartIfNeeded() {
        guard scenePhase == .active else { return }
        if DGKernelIsReady() {
            if apps.isEmpty && !loadingApps {
                loadAppsFromSpringBoard()
            }
            return
        }
        guard !kernelBusy else { return }
        initializeKernel()
    }

    private func initializeKernel() {
        guard !kernelBusy else { return }
        let preparationID = listFeedback.beginPreparation()
        kernelBusy = true
        kernelMessage = "正在解析 KASLR 并激活内核读写…"
        appendLog("== Initialize Terminus ==")
        let started = Date()
        logKernel("init start ready=\(DGKernelIsReady())")
        DGKernelInit({ line in
            appendLog(line ?? "")
        }, { ok, message in
            DispatchQueue.main.async {
                kernelBusy = false
                kernelReady = ok
                kernelMessage = message ?? (ok ? "Kernel ready" : "初始化失败")
                listFeedback.finishPreparation(preparationID, succeeded: ok, message: message)
                logKernel(String(format: "init done ok=%@ elapsed=%.1fs",
                    ok ? "YES" : "NO", Date().timeIntervalSince(started)))
                if ok {
                    if scenePhase == .active {
                        loadAppsFromSpringBoard()
                    } else {
                        logKernel("app-list deferred: scene inactive")
                    }
                } else if DGWorkerOperationQuarantined() {
                    unsafeKernelAlert = true
                }
            }
        })
    }

    private func testRemoteCall() {
        kernelBusy = true
        appendLog("== RemoteCall self-test ==")
        DGTestRemoteCall({ line in
            appendLog(line ?? "")
        }, { ok, message in
            DispatchQueue.main.async {
                kernelBusy = false
                kernelMessage = message ?? (ok ? "RemoteCall OK" : "RemoteCall 失败")
            }
        })
    }

    private func parseApps(_ objects: [Any]) -> [InstalledApp] {
        var parsed: [InstalledApp] = []
        for case let dict as NSDictionary in objects {
            let bundleID = dict["bundleID"] as? String ?? ""
            if bundleID.isEmpty { continue }
            let name = dict["name"] as? String ?? bundleID
            let version = dict["version"] as? String ?? ""
            let build = dict["build"] as? String ?? ""
            let type = dict["applicationType"] as? String ?? ""
            let trackID = (dict["trackID"] as? NSNumber)?.int64Value ?? 0
            parsed.append(InstalledApp(bundleID: bundleID, name: name,
                                       version: version, build: build,
                                       applicationType: type,
                                       trackID: trackID))
        }
        parsed.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        return parsed
    }

    private func loadAppsFromSpringBoard(completion: (() -> Void)? = nil) {
        guard scenePhase == .active else {
            appendLog("app-list skipped: scene inactive")
            completion?()
            return
        }
        guard !loadingApps else { completion?(); return }
        loadingApps = true
        appsError = nil
        appendLog("== Read LSApplicationWorkspace via SpringBoard ==")
        let started = Date()
        DGInstalledAppsFromSpringBoard({ line in
            appendLog(line ?? "")
        }, { list, error in
            DispatchQueue.main.async {
                loadingApps = false
                if let objects = list as? [Any] {
                    let parsed = parseApps(objects)
                    receivedLiveList = true
                    apps = parsed
                    logKernel(String(format: "app-list ok count=%d elapsed=%.1fs",
                        parsed.count, Date().timeIntervalSince(started)))
                    if parsed.isEmpty {
                        appsError = "SpringBoard 返回空应用列表。"
                    }
                    prepareIcons()
                } else {
                    appsError = error ?? "读取 SpringBoard 应用列表失败"
                }
                refreshKernelStatus()
                completion?()
            }
        })
    }

    @MainActor
    private func refreshApps() async {
        if loadingApps { return }
        await withCheckedContinuation { continuation in
            loadAppsFromSpringBoard {
                continuation.resume()
            }
        }
    }

    private func prepareIcons() {
        // Changes to visible apps automatically replace the SwiftUI task.
        guard !iconsLoading, !apps.isEmpty else { return }
        iconReload += 1
    }

    @MainActor
    private func runIconBatch(_ visible: [InstalledApp]) async {
        guard !Task.isCancelled else { return }
        iconsLoading = !visible.isEmpty
        defer { if !Task.isCancelled { iconsLoading = false } }
        let installed = Set(apps.map(\.bundleID))
        if icons.keys.contains(where: { !installed.contains($0) }) {
            icons = icons.filter { installed.contains($0.key) }
        }
        guard !visible.isEmpty else { return }
        var retries = iconRetries
        retries.retain(installed)

        // Include local system icons. Publish one update per chunk, starting
        // with the first screenful instead of waiting for the entire list.
        var pending = visible.map(\.bundleID).filter { icons[$0] == nil }[...]
        var loaded = 0
        while !pending.isEmpty {
            let chunk = pending.prefix(32)
            let local = await AppListCache.shared.loadIcons(chunk)
            guard !Task.isCancelled else { return }
            if !local.isEmpty { icons.merge(local) { current, _ in current } }
            loaded += local.count
            pending = pending.dropFirst(chunk.count)
        }

        let targets = visible.filter { !$0.isSystemApp }

        // 2) 仅补齐缺失且已到重试时间的图标。
        let need = targets.filter {
            icons[$0.bundleID] == nil && retries.canRequest($0.bundleID)
        }
        var appStoreApps: [InstalledApp] = []
        var sideloaded: [InstalledApp] = []
        for app in need {
            if app.trackID > 0 {
                appStoreApps.append(app)
            } else {
                sideloaded.append(app)
            }
        }

        var fetched: [String: UIImage] = [:]

        // App Store：按 itemID 下载 artwork，最多 4 个并发。
        if !appStoreApps.isEmpty {
            let results = await withTaskGroup(
                of: (String, UIImage?).self) { group -> [(String, UIImage?)] in
                var next = 0
                let limit = 4
                while next < limit && next < appStoreApps.count {
                    let app = appStoreApps[next]
                    next += 1
                    group.addTask { @MainActor in
                        let image = await self.downloadArtworkIcon(
                            trackID: app.trackID)
                        return (app.bundleID, image)
                    }
                }
                var collected: [(String, UIImage?)] = []
                while let result = await group.next() {
                    guard !Task.isCancelled else { break }
                    collected.append(result)
                    if next < appStoreApps.count {
                        let app = appStoreApps[next]
                        next += 1
                        group.addTask { @MainActor in
                            let image = await self.downloadArtworkIcon(
                                trackID: app.trackID)
                            return (app.bundleID, image)
                        }
                    }
                }
                return collected
            }
            guard !Task.isCancelled else { return }
            for (bundleID, image) in results {
                guard !Task.isCancelled else { return }
                if let image {
                    fetched[bundleID] = image
                    retries.recordSuccess(bundleID)
                } else if let fallback = await downloadArtworkByBundleID(bundleID) {
                    fetched[bundleID] = fallback
                    retries.recordSuccess(bundleID)
                } else {
                    retries.recordFailure(bundleID)
                }
            }
        }

        // 非 App Store（重签包）：按 bundleId 查一次 artwork；失败记为缺图。
        for app in sideloaded {
            guard !Task.isCancelled else { return }
            if let image = await downloadArtworkByBundleID(app.bundleID) {
                fetched[app.bundleID] = image
                retries.recordSuccess(app.bundleID)
            } else {
                retries.recordFailure(app.bundleID)
            }
        }

        guard !Task.isCancelled else { return }
        if retries != iconRetries { iconRetries = retries }
        if !fetched.isEmpty {
            icons.merge(fetched) { _, new in new }
            do {
                let failures = try await AppListCache.shared.saveIcons(fetched)
                if failures > 0 { appendLog("图标缓存写入失败：\(failures) 个") }
            } catch is CancellationError {
                return
            } catch {
                appendLog("图标缓存写入失败：\(error.localizedDescription)")
            }
        }
        guard !Task.isCancelled else { return }
        let missingIDs = targets.filter { icons[$0.bundleID] == nil }.map { $0.bundleID }
        appendLog("图标缓存: 本地命中 \(loaded)，后台获取 \(fetched.count)，缺图 \(missingIDs.count) \(missingIDs.prefix(8).joined(separator: ","))")
    }

    @MainActor
    private func downloadArtworkIcon(trackID: Int64) async -> UIImage? {
        for country in ["CN", "US"] {
            guard !Task.isCancelled else { return nil }
            guard let lookupURL = URL(string:
                "https://itunes.apple.com/lookup?id=\(trackID)&country=\(country)") else {
                continue
            }
            var request = URLRequest(url: lookupURL)
            request.timeoutInterval = 8
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(LookupResponse.self, from: data),
                  let artwork = decoded.results?.first?.artworkUrl100 else {
                continue
            }
            if let image = await downloadArtwork(artwork) { return image }
        }
        return nil
    }

    @MainActor
    private func downloadArtworkByBundleID(_ bundleID: String) async -> UIImage? {
        for country in ["CN", "US"] {
            guard !Task.isCancelled else { return nil }
            var components = URLComponents(string: "https://itunes.apple.com/lookup")
            components?.queryItems = [
                URLQueryItem(name: "bundleId", value: bundleID),
                URLQueryItem(name: "country", value: country),
            ]
            guard let url = components?.url else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(LookupResponse.self, from: data),
                  let artwork = decoded.results?.first?.artworkUrl100 else {
                continue
            }
            if let image = await downloadArtwork(artwork) { return image }
        }
        return nil
    }

    @MainActor
    private func downloadArtwork(_ artwork: String) async -> UIImage? {
        let hiRes = artwork.replacingOccurrences(
            of: "100x100bb", with: "180x180bb")
        for candidate in [hiRes, artwork] {
            guard !Task.isCancelled else { return nil }
            guard let url = URL(string: candidate) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let image = await AppListCache.shared.decodeArtwork(data) {
                return image
            }
        }
        return nil
    }

    private func versionSheetDismissed() {
        guard returnToDesktopOnDismiss else { return }
        returnToDesktopOnDismiss = false
        guard scenePhase == .active else { return }
        if DGWorkerOperationActive() {
            // Never suspend our own process while a RemoteCall is still in
            // flight: the worker thread would freeze mid-handoff and leave
            // SpringBoard's exception state wedged.
            returnToDesktopWhenIdle()
            return
        }
        guard !DGWorkerOperationQuarantined() else { return }
        UIApplication.shared.perform(NSSelectorFromString("suspend"))
    }

    private func returnToDesktopWhenIdle() {
        Task { @MainActor in
            var waited = 0
            while DGWorkerOperationActive() && waited < 600 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            guard scenePhase == .active,
                  !DGWorkerOperationActive(),
                  !DGWorkerOperationQuarantined() else { return }
            UIApplication.shared.perform(NSSelectorFromString("suspend"))
        }
    }
}

private struct AppListIcon: View {
    let icon: UIImage?
    var fallbackInitial: Character? = nil
    var artworkURL: URL? = nil

    var body: some View {
        Group {
            if let icon {
                Image(uiImage: icon).resizable().scaledToFill()
            } else if let artworkURL {
                AsyncImage(url: artworkURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var placeholder: some View {
        if let fallbackInitial {
            Text(String(fallbackInitial))
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.accentColor.opacity(0.12))
        } else {
            Image(systemName: "app.fill")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.secondary.opacity(0.12))
        }
    }
}

private struct InstalledAppRow: View {
    let app: InstalledApp
    let icon: UIImage?
    let pinned: Bool

    var body: some View {
        HStack(spacing: 12) {
            AppListIcon(icon: icon, fallbackInitial: app.name.first)
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            title.fixedSize()
                            subtitle
                                .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        version.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        subtitle
                        version
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var title: some View {
        HStack(spacing: 5) {
            Text(app.name.isEmpty ? app.bundleID : app.name)
                .font(.body.weight(.semibold))
                .lineLimit(2)
            if pinned {
                Image(systemName: "star.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                    .accessibilityLabel("已收藏")
            }
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if app.trackID <= 0 {
            Text(app.isSystemApp ? "系统应用" : "非 App Store 应用")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var version: some View {
        Text(app.version.isEmpty ? "版本未知" : app.version)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel("已安装版本 \(app.version.isEmpty ? "未知" : app.version)")
    }
}

private struct VersionAppSummary: View {
    let app: InstalledApp
    let icon: UIImage?
    let artworkURL: URL?
    let isInstalled: Bool
    let trackID: Int64

    private var status: String {
        guard isInstalled else { return "未安装" }
        return app.version.isEmpty ? "已安装 · 版本未知" : "已安装 \(app.version)"
    }

    var body: some View {
        DisclosureGroup {
            LabeledContent("Bundle ID") {
                Text(verbatim: app.bundleID)
                    .textSelection(.enabled)
            }
            LabeledContent("App Store ID") {
                Text(trackID > 0 ? String(trackID) : "暂无")
                    .textSelection(.enabled)
            }
        } label: {
            HStack(spacing: 14) {
                AppListIcon(icon: icon, fallbackInitial: app.name.first, artworkURL: artworkURL)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name)
                        .font(.title3.weight(.semibold))
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityHint("展开或收起应用标识信息")
        }
    }
}

private struct VersionHistorySection: View {
    let versions: [VersionItem]
    let installedVersion: String
    @Binding var searchText: String
    let busy: Bool
    let proxy: ScrollViewProxy
    let select: (VersionItem) -> Void

    @State private var folds = VersionHistoryFolds()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let result = VersionHistoryResult(versions: versions, query: searchText,
                                          installedVersion: installedVersion)
        if result.versions.isEmpty {
            Section {
                ContentUnavailableView {
                    Label("没有匹配的版本", systemImage: "magnifyingglass")
                } description: {
                    Text("试试其他版本号或日期。")
                } actions: {
                    if !result.query.isEmpty {
                        Button("显示全部版本") { searchText = "" }
                    }
                }
            } header: {
                historyHeader(result)
            }
        }
        ForEach(result.groups) { group in
            let collapsed = folds.isCollapsed(group.id, query: result.query)
            Section {
                groupButton(group, collapsed: collapsed, query: result.query)
                if !collapsed {
                    ForEach(group.versions) { version in
                        VersionHistoryRow(item: version, latest: result.latestID == version.id,
                                          matchesInstalled: result.installedIDs.contains(version.id),
                                          repeated: result.repeatedIDs.contains(version.id)) {
                            select(version)
                        }
                        .disabled(busy)
                        .id(version.id)
                    }
                }
            } header: {
                if group.id == result.groups.first?.id {
                    historyHeader(result)
                }
            }
        }
        .onChange(of: result.query) { _, _ in folds.resetSearch() }
    }

    private func groupButton(_ group: VersionHistoryGroup, collapsed: Bool, query: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .default) {
                folds.toggle(group.id, query: query)
            }
        } label: {
            HStack(spacing: 8) {
                Text(group.title)
                    .font(.headline)
                Spacer()
                Text("\(group.versions.count) 个")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: collapsed ? "chevron.forward" : "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(collapsed ? "已折叠" : "已展开")
        .accessibilityHint(collapsed ? "展开此组版本" : "收起此组版本")
    }

    private func historyHeader(_ result: VersionHistoryResult) -> some View {
        let summary = HStack(spacing: 8) {
            Text("历史版本")
                .font(.headline)
                .foregroundStyle(.primary)
            Text(result.query.isEmpty ? "共 \(result.total) 个" : "\(result.versions.count) / \(result.total)")
                .font(.subheadline)
                .monospacedDigit()
        }
        return Group {
            if let location = result.location {
                let locate = Button {
                    withAnimation(reduceMotion ? nil : .default) {
                        folds.reveal(location, query: result.query)
                        if location.clearSearch { searchText = "" }
                    } completion: {
                        withAnimation(reduceMotion ? nil : .default) {
                            proxy.scrollTo(location.id, anchor: .center)
                        }
                    }
                } label: {
                    Label("定位当前版本", systemImage: "scope")
                        .font(.subheadline)
                        .foregroundStyle(.tint)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityHint(location.clearSearch ? "清空搜索并定位到当前版本" : "定位到已安装的版本号")
                ViewThatFits(in: .horizontal) {
                    HStack {
                        summary.fixedSize()
                        Spacer()
                        locate.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        summary
                        locate
                    }
                }
            } else {
                summary
            }
        }
        .textCase(nil)
    }
}

private struct VersionHistoryRow: View {
    let item: VersionItem
    let latest: Bool
    let matchesInstalled: Bool
    let repeated: Bool
    let select: () -> Void

    var body: some View {
        Group {
            if matchesInstalled {
                details
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("长按查看版本详情")
            } else {
                Button(action: select) { details }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开安装确认页，长按查看版本详情")
            }
        }
        .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
        .contextMenu {
            Button {
                UIPasteboard.general.string = String(item.id)
            } label: {
                Label("复制版本 ID  \(String(item.id))", systemImage: "doc.on.doc")
            }
            if let date = item.created_at, !date.isEmpty {
                Button {
                    UIPasteboard.general.string = date
                } label: {
                    Label("复制时间  \(date)", systemImage: "clock")
                }
            }
        }
    }

    private var details: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    versionTitle.fixedSize()
                    Spacer(minLength: 0)
                    metadata(alignment: .trailing).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    versionTitle
                    metadata(alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "arrow.down.circle")
                .font(.title2)
                .foregroundStyle(.tint)
                .opacity(matchesInstalled ? 0 : 1)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var versionTitle: some View {
        let title = Text(item.version.isEmpty ? "未知版本" : item.version)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
        return VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    title
                    badges
                }
                VStack(alignment: .leading, spacing: 4) {
                    title
                    badges
                }
            }
            if repeated || item.version.isEmpty {
                Text("ID \(String(item.id))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
    }

    @ViewBuilder
    private var badges: some View {
        if latest {
            badge("最新", color: .green)
        }
        if matchesInstalled {
            badge(repeated ? "同版本" : "已安装", color: .blue)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .fixedSize()
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.20), in: Capsule())
    }

    @ViewBuilder
    private func metadata(alignment: HorizontalAlignment) -> some View {
        let date = item.displayDate
        if !date.isEmpty || (item.size ?? 0) > 0 {
            VStack(alignment: alignment, spacing: 2) {
                if !date.isEmpty {
                    Text(date)
                        .font(.caption)
                }
                if let size = item.size, size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.footnote)
                }
            }
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }
}

private struct VersionConfirmationSheet: View {
    let app: InstalledApp
    let icon: UIImage?
    let artworkURL: URL?
    let isInstalled: Bool
    let version: VersionItem
    let repeated: Bool
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var summaryHeight: CGFloat = 192
    @State private var actionsHeight: CGFloat = 68

    private var current: String {
        guard isInstalled else { return "未安装" }
        return app.version.isEmpty ? "版本未知" : app.version
    }

    private var target: String {
        version.version.isEmpty ? "ID \(String(version.id))" : version.version
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AppListIcon(icon: icon, fallbackInitial: app.name.first, artworkURL: artworkURL)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name.isEmpty ? app.bundleID : app.name)
                            .font(.title3.bold())
                            .accessibilityAddTraits(.isHeader)
                        if isInstalled {
                            HStack(spacing: 5) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                                Text("安装会覆盖当前版本")
                            }
                            .font(.subheadline)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 9) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            versionLabel("当前版本", value: current).fixedSize()
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            Spacer(minLength: 0)
                            versionLabel("目标版本", value: target, highlighted: true).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            versionLabel("当前版本", value: current)
                            versionLabel("目标版本", value: target, highlighted: true)
                        }
                    }
                    let hasMetadata = !version.displayDate.isEmpty || (version.size ?? 0) > 0
                    let showID = repeated && !version.version.isEmpty
                    if hasMetadata || showID {
                        Divider()
                    }
                    if hasMetadata {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 20) { metadata.fixedSize() }
                            VStack(alignment: .leading, spacing: 8) { metadata }
                        }
                        .foregroundStyle(.secondary)
                    }
                    if showID {
                        LabeledContent("版本 ID", value: String(version.id))
                    }
                }
                .font(.subheadline)
                .monospacedDigit()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                summaryHeight = $0
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button(role: .cancel) { dismiss() } label: {
                    Text("取消").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button(action: confirm) {
                    Text("确认安装").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .background(Color(uiColor: .systemGroupedBackground))
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                actionsHeight = $0
            }
        }
        .frame(idealHeight: summaryHeight + actionsHeight)
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .presentationDetents([.height(summaryHeight + actionsHeight)])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var metadata: some View {
        if !version.displayDate.isEmpty {
            Label(version.displayDate, systemImage: "calendar")
                .accessibilityLabel("日期 \(version.displayDate)")
        }
        if let bytes = version.size, bytes > 0 {
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            Label(size, systemImage: "shippingbox")
                .accessibilityLabel("大小 \(size)")
        }
    }

    private func versionLabel(_ title: LocalizedStringKey, value: String, highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(highlighted ? Color.accentColor : Color.primary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AppVersionsView: View {
    let app: InstalledApp
    let icon: UIImage?
    let artworkURL: URL?
    let isInstalled: Bool
    let appendLog: (String) -> Void
    @Binding var logs: [String]
    let onSubmitted: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var trackID: Int64
    @State private var versions: [VersionItem] = []
    @State private var versionSearch = ""
    @State private var loading = false
    @State private var errorFeedback: HistoryLoadFeedback?
    @State private var pendingVersion: VersionItem?
    @State private var submitting = false
    @State private var submissionError: String?

    private var installedVersion: String { isInstalled ? app.version : "" }

    init(app: InstalledApp, icon: UIImage? = nil, artworkURL: URL? = nil, initialTrackID: Int64 = 0,
         isInstalled: Bool = true,
         appendLog: @escaping (String) -> Void,
         logs: Binding<[String]> = .constant([]),
         onSubmitted: @escaping () -> Void = {}) {
        self.app = app
        self.icon = icon
        self.artworkURL = artworkURL
        self.isInstalled = isInstalled
        self.appendLog = appendLog
        _logs = logs
        self.onSubmitted = onSubmitted
        _trackID = State(initialValue: initialTrackID > 0 ? initialTrackID : app.trackID)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        VersionAppSummary(app: app, icon: icon, artworkURL: artworkURL,
                                          isInstalled: isInstalled, trackID: trackID)
                    }

                    if submitting {
                        Section {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(isInstalled
                                     ? "正在提交降级请求，请勿锁屏或切换应用…"
                                     : "正在提交安装请求，请勿锁屏或切换应用…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let submissionError {
                        Section("提交失败") {
                            Text(submissionError)
                                .font(.callout)
                        }
                    }

                    if loading && versions.isEmpty {
                        Section {
                            HStack {
                                ProgressView()
                                Text("正在读取历史版本…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let errorFeedback {
                        Section {
                            AppIssueView(title: errorFeedback.title, message: errorFeedback.message,
                                         details: errorFeedback.details, logs: $logs)
                        }
                    }

                    if !versions.isEmpty {
                        VersionHistorySection(versions: versions,
                                              installedVersion: installedVersion,
                                              searchText: $versionSearch,
                                              busy: submitting,
                                              proxy: proxy) { version in
                            pendingVersion = version
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 16, for: .scrollContent)
                .scrollDismissesKeyboard(.interactively)
            }
            .searchable(text: $versionSearch,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索版本号或日期")
            .autocorrectionDisabled()
            .navigationTitle("版本选择")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        if loading && !versions.isEmpty {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .accessibilityLabel("刷新历史版本")
                    .disabled(loading || submitting)
                }
            }
            .task {
                await load()
            }
            .onDisappear { submitting = false }
            .sheet(item: $pendingVersion) { version in
                let repeated = VersionHistoryResult(versions: versions, query: "").repeatedIDs.contains(version.id)
                VersionConfirmationSheet(app: app, icon: icon, artworkURL: artworkURL,
                                         isInstalled: isInstalled, version: version, repeated: repeated) {
                    guard pendingVersion?.id == version.id, !submitting else { return }
                    pendingVersion = nil
                    submit(version)
                }
            }
            .interactiveDismissDisabled(submitting)
        }
    }

    @MainActor
    private func load() async {
        guard !loading else { return }
        loading = true
        errorFeedback = nil
        guard trackID > 0 else {
            loading = false
            errorFeedback = HistoryLoadFeedback(VersionError.noTrackID)
            appendLog("历史版本查询不可用 \(app.bundleID): \(VersionError.noTrackID.localizedDescription)")
            return
        }
        do {
            versions = try await fetchVersions(trackID)
            if versions.isEmpty {
                errorFeedback = HistoryLoadFeedback(VersionError.noHistory)
                appendLog("历史版本查询无记录 \(app.bundleID)")
            }
        } catch {
            errorFeedback = HistoryLoadFeedback(error)
            appendLog("历史版本读取失败 \(app.bundleID): \(error.localizedDescription)")
        }
        loading = false
    }

    @MainActor
    private func fetchVersions(_ id: Int64) async throws -> [VersionItem] {
        guard let url = URL(string: "https://iosdump.apdoilaan.work/history/\(id)") else {
            throw VersionError.noHistory
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw VersionError.badHTTP(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(HistoryResponse.self, from: data)
        return (decoded.data ?? []).sorted {
            $0.external_identifier > $1.external_identifier
        }
    }

    private func submit(_ version: VersionItem) {
        submitting = true
        submissionError = nil
        appendLog("\(isInstalled ? "开始降级" : "开始安装") \(app.name) \(version.version) " +
                  "(external_identifier=\(version.external_identifier))")
        DGStartDowngrade(trackID, version.external_identifier, app.bundleID,
                         isInstalled, { line in
            appendLog(line ?? "")
        }, { ok, message in
            DispatchQueue.main.async {
                guard submitting else { return }
                submitting = false
                if ok {
                    onSubmitted()
                    dismiss()
                } else {
                    let reason = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    submissionError = reason.isEmpty ? "请稍后重试。" : reason
                }
            }
        })
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var showSystemApps: Bool
    @Binding var showSideloaded: Bool
    let kernelReady: Bool
    let kernelMessage: String
    let kernelBusy: Bool
    @Binding var logs: [String]
    let onRetryKernel: () -> Void
    let onRemoteCall: () -> Void
    let onKernelcacheImported: () -> Void

    private let rowInsets = EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)

    private var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("应用列表") {
                    Toggle(isOn: $showSystemApps) {
                        row("系统应用", icon: .symbol("square.grid.2x2.fill", .blue))
                    }
                    Toggle(isOn: $showSideloaded) {
                        row("自签应用", icon: .symbol("signature", .indigo))
                    }
                }
                .listRowInsets(rowInsets)

                Section("关于我们") {
                    externalLink("TG频道", value: "为爱发电", icon: .app("SettingsTelegram"),
                                 destination: dgChannelURL, hint: "打开 Telegram 频道")
                    externalLink("QQ群聊", value: "加入群聊", icon: .app("SettingsQQ"),
                                 destination: dgQQGroupURL, hint: "打开 QQ 群邀请")
                    externalLink("证书购买", value: "点击购买", icon: .symbol("creditcard.fill", .orange),
                                 destination: URL(string: "https://pay.weiaifa.com/")!, hint: "打开证书购买网站")
                }
                .listRowInsets(rowInsets)

                Section("项目信息") {
                    row("软件版本", icon: .symbol("info.circle.fill", .blue), value: versionLabel)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("软件版本")
                        .accessibilityValue(versionLabel)
                    externalLink("版本接口", value: "iOSdump", icon: .symbol("server.rack", .teal),
                                 destination: URL(string: "https://t.me/iosdumpzzz")!, hint: "打开接口来源的 Telegram 频道")
                    externalLink("内核漏洞", value: "Terminus", icon: .symbol("cpu", .indigo),
                                 destination: URL(string: "https://github.com/Revealer-team/Terminus")!, hint: "查看 GitHub 项目来源")
                }
                .listRowInsets(rowInsets)

                Section("高级") {
                    NavigationLink {
                        AdvancedView(kernelReady: kernelReady,
                                     kernelMessage: kernelMessage,
                                     kernelBusy: kernelBusy,
                                     logs: $logs,
                                     onRetryKernel: onRetryKernel,
                                     onRemoteCall: onRemoteCall,
                                     onKernelcacheImported: onKernelcacheImported)
                    } label: {
                        row("调试与日志", icon: .symbol("waveform.path.ecg", .gray))
                    }
                }
                .listRowInsets(rowInsets)
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(18)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func externalLink(_ title: LocalizedStringKey, value: String, icon: RowIcon,
                              destination: URL, hint: LocalizedStringKey) -> some View {
        Link(destination: destination) {
            row(title, icon: icon, value: value, external: true)
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityHint(Text(hint))
    }

    private func row(_ title: LocalizedStringKey, icon: RowIcon,
                     value: String? = nil, external: Bool = false) -> some View {
        HStack(spacing: 12) {
            icon
            let label = Text(title).foregroundStyle(Color.primary)
            if let value {
                let detail = Text(verbatim: value).foregroundStyle(external ? Color.accentColor : Color.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        label.fixedSize()
                        Spacer(minLength: 10)
                        detail.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        label
                        detail.font(.subheadline)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                label
            }
            if external {
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private enum RowIcon: View {
        case app(String)
        case symbol(String, Color)

        var body: some View {
            Group {
                switch self {
                case .app(let asset):
                    Image(asset).renderingMode(.original).resizable().scaledToFit()
                case .symbol(let name, let color):
                    Image(systemName: name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(color.gradient)
                }
            }
            .frame(width: 29, height: 29)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
        }
    }
}

private struct AdvancedView: View {
    let kernelReady: Bool
    let kernelMessage: String
    let kernelBusy: Bool
    @Binding var logs: [String]
    let onRetryKernel: () -> Void
    let onRemoteCall: () -> Void
    let onKernelcacheImported: () -> Void

    @State private var showKernelcacheImporter = false
    @State private var importMessage: String?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    LogsView(logs: $logs)
                } label: {
                    Label("查看运行日志", systemImage: "doc.text")
                }
                LogExportButton(logs: logs)
            } header: {
                Text("日志")
            }

            Section("内核") {
                HStack(spacing: 10) {
                    Image(systemName: kernelReady ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(kernelReady ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kernelReady ? "Terminus 已就绪" :
                             (kernelBusy ? "Terminus 正在初始化…" : "Terminus 未初始化"))
                            .font(.headline)
                        Text(kernelMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if kernelBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                if !kernelReady && !kernelBusy {
                    Button {
                        onRetryKernel()
                    } label: {
                        Label("重试自动初始化", systemImage: "arrow.clockwise")
                    }
                }
                Button {
                    showKernelcacheImporter = true
                } label: {
                    Label("导入 kernelcache（其他机型）", systemImage: "square.and.arrow.down")
                }
                if let importMessage, !importMessage.isEmpty {
                    Text(importMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("调试") {
                Button {
                    onRemoteCall()
                } label: {
                    Label("RemoteCall 自检", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .disabled(kernelBusy || !kernelReady)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("调试与日志")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showKernelcacheImporter,
                      allowedContentTypes: [.data, .item]) { result in
            switch result {
            case .success(let url):
                let error = DGImportKernelcache(url)
                if let error, !error.isEmpty {
                    importMessage = "kernelcache 导入失败：\(error)"
                } else {
                    importMessage = "kernelcache 已导入；正在重新初始化…"
                    onKernelcacheImported()
                }
            case .failure(let error):
                importMessage = "kernelcache 导入取消：\(error.localizedDescription)"
            }
        }
    }
}

private struct AppIssueView: View {
    let title: String
    let message: String
    let details: String
    @Binding var logs: [String]
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "exclamationmark.circle")
                .font(.callout.weight(.semibold))
            Text(message).font(.callout).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    Button("查看原因") { showDetails = true }.fixedSize()
                    LogExportButton(logs: logs).fixedSize()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Button("查看原因") { showDetails = true }
                    LogExportButton(logs: logs)
                }
            }
            .font(.callout)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showDetails) {
            NavigationStack {
                List {
                    Section("具体原因") {
                        Text(details).font(.callout).textSelection(.enabled)
                    }
                    Section("环境信息") {
                        let environment = LogEnvironment.current
                        LabeledContent("应用版本", value: environment.appVersion)
                        LabeledContent("设备标识", value: environment.deviceModel)
                        LabeledContent("系统版本", value: environment.systemVersion)
                    }
                    Section {
                        NavigationLink("查看运行日志") { LogsView(logs: $logs) }
                        LogExportButton(logs: logs)
                    }
                }
                .navigationTitle("原因详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { showDetails = false }
                    }
                }
            }
        }
    }
}

private struct LogsView: View {
    @Binding var logs: [String]
    @State private var query = ""
    @State private var confirmClear = false
    @State private var clearing = false
    @State private var clearError: String?
    @State private var feedback: String?

    var body: some View {
        let preview = LogPreview(lines: logs, query: query)
        Group {
            if clearing {
                ProgressView("正在清空日志…")
            } else if logs.isEmpty {
                ContentUnavailableView("暂无运行日志", systemImage: "doc.text")
            } else if preview.blocks.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                List {
                    ForEach(preview.blocks) { block in
                        Section {
                            ForEach(block.entries) { entry in
                                logRow(entry)
                            }
                        } header: {
                            HStack {
                                Text(block.minute ?? "未标记时间")
                                Spacer()
                                Text("\(block.entries.count) 条")
                            }
                            .monospacedDigit()
                        }
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .navigationTitle("运行日志")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索日志")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    copy(preview.copyText)
                } label: {
                    Label(query.isEmpty ? "复制当前列表" : "复制搜索结果", systemImage: "doc.on.doc")
                }
                .disabled(clearing || preview.blocks.isEmpty)
                LogExportButton(logs: logs)
                    .labelStyle(.iconOnly)
                    .disabled(clearing)
                Button("清空日志", systemImage: "trash", role: .destructive) { confirmClear = true }
                    .disabled(clearing)
                    .confirmationDialog("清空全部日志？", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("清空全部日志", role: .destructive, action: clear)
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("包括未显示的历史日志，清空后无法恢复。")
                    }
            }
        }
        .alert("未能清空全部日志", isPresented: Binding(
            get: { clearError != nil }, set: { if !$0 { clearError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(clearError ?? "")
        }
        .overlay(alignment: .bottom) {
            if let feedback {
                Label(feedback, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .padding(.horizontal).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding()
                    .allowsHitTesting(false)
                    .task(id: feedback) {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        self.feedback = nil
                    }
            }
        }
    }

    private func logRow(_ entry: LogPreview.Entry) -> some View {
        let isError = entry.isError
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if isError {
                Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("错误")
            }
            Text(verbatim: entry.line)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
        }
        .foregroundStyle(isError ? Color.red : Color.primary)
        .contextMenu {
            Button("复制此条", systemImage: "doc.on.doc") { copy(entry.line) }
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        feedback = "已复制"
    }

    private func clear() {
        guard !clearing else { return }
        clearing = true
        AppLogFile.clear { result in
            clearing = false
            switch result {
            case .success:
                logs.removeAll()
                query = ""
                feedback = "日志已清空"
            case .failure(let error):
                clearError = error.localizedDescription
            }
        }
    }
}

private struct LogExportButton: View {
    let logs: [String]

    @State private var preparing = false
    @State private var snapshot: LogSnapshot?
    @State private var showFailure = false
    @State private var failureMessage = ""
    @State private var offerRecent = false

    var body: some View {
        Button {
            export()
        } label: {
            if preparing {
                ProgressView("正在准备日志…")
            } else {
                Label("导出日志", systemImage: "square.and.arrow.up")
            }
        }
        .disabled(preparing)
        .accessibilityHint("含历史日志和设备信息")
        .sheet(item: $snapshot) { file in
            LogShareSheet(snapshot: file)
        }
        .alert("无法导出日志", isPresented: $showFailure) {
            if offerRecent && !logs.isEmpty {
                Button("仅导出最近 \(logs.count) 条") { export(recent: logs) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(failureMessage)
        }
    }

    private func export(recent: [String]? = nil) {
        guard !preparing else { return }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                snapshot = try await LogSnapshot.prepare(recent: recent)
            } catch {
                offerRecent = recent == nil
                failureMessage = error.localizedDescription
                showFailure = true
            }
        }
    }
}

private struct LogShareSheet: UIViewControllerRepresentable {
    let snapshot: LogSnapshot

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [snapshot.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [snapshot] _, _, _, _ in
            snapshot.removeTemporaryFile()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}


// MARK: - App Store search

struct StoreSearchView: View {
    @Binding var query: String
    @Binding var recent: RecentStoreSearches
    let installedApps: [InstalledApp]
    let icons: [String: UIImage]
    let appendLog: (String) -> Void
    @Binding var logs: [String]
    let onSubmitted: () -> Void
    let onDismiss: () -> Void

    @AppStorage("DGStoreRegion") private var region = StoreRegion.automatic
    @State private var picked: StoreSearchItem?
    @State private var retry = 0
    @State private var response: (request: Search, items: [StoreSearchItem], failure: String?)?

    private struct Search: Equatable {
        let term: String
        let region: StoreRegion
        let retry: Int
    }

    var body: some View {
        let request = Search(term: query.trimmingCharacters(in: .whitespacesAndNewlines),
                             region: region, retry: retry)
        List {
            Section {
                if request.term.isEmpty {
                    recentRows
                } else if let response, response.request == request {
                    if let failure = response.failure {
                        AppIssueView(title: "搜索失败", message: "检查网络连接后重试。",
                                     details: failure, logs: $logs)
                        Button("重新搜索", systemImage: "arrow.clockwise") { retry += 1 }
                    } else if response.items.isEmpty {
                        ContentUnavailableView("没有找到应用", systemImage: "magnifyingglass",
                                               description: Text("换个名称或切换商店地区试试。"))
                    } else {
                        ForEach(response.items) { item in
                            Button {
                                recent.record(request.term)
                                picked = item
                            } label: {
                                row(item)
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16))
                            .accessibilityHint("查看历史版本")
                        }
                    }
                } else {
                    ProgressView("正在搜索 App Store…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical)
                }
            } header: {
                HStack {
                    if request.term.isEmpty {
                        Text(recent.terms.isEmpty ? "应用搜索" : "最近搜索")
                    } else if let response, response.request == request, response.failure == nil {
                        Text("搜索结果 · \(response.items.count)")
                    } else {
                        Text("搜索结果")
                    }
                    Spacer()
                    Menu {
                        Picker("商店地区", selection: $region) {
                            ForEach(StoreRegion.allCases, id: \.self) { option in
                                Text(option == .automatic ? "自动（中国大陆 → 美国）" : option.title).tag(option)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                            Text(region.title)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .foregroundStyle(.tint)
                        .frame(minHeight: 44)
                    }
                    .accessibilityLabel("商店地区")
                    .accessibilityValue(region.title)
                }
                .textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 4, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .task(id: request) { await search(request) }
        .sheet(item: $picked, onDismiss: onDismiss) { item in
            let installed = item.installed(in: installedApps)
            AppVersionsView(app: installed ?? InstalledApp(bundleID: item.bundleId, name: item.trackName,
                                                           version: "", build: "", applicationType: "User",
                                                           trackID: item.trackId),
                            icon: icons[installed?.bundleID ?? item.bundleId],
                            artworkURL: item.artworkURL,
                            initialTrackID: item.trackId,
                            isInstalled: installed != nil,
                            appendLog: appendLog,
                            logs: $logs,
                            onSubmitted: onSubmitted)
        }
    }

    @ViewBuilder
    private var recentRows: some View {
        if recent.terms.isEmpty {
            ContentUnavailableView("输入应用名称", systemImage: "storefront")
        } else {
            ForEach(recent.terms, id: \.self) { term in
                Button {
                    query = term
                    recent.record(term)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock").foregroundStyle(.secondary)
                        Text(term).lineLimit(2)
                        Spacer()
                        Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("清空最近搜索", role: .destructive) { recent = RecentStoreSearches() }
        }
    }

    private func row(_ item: StoreSearchItem) -> some View {
        let installed = item.installed(in: installedApps)
        return HStack(spacing: 12) {
            AppListIcon(icon: icons[installed?.bundleID ?? item.bundleId],
                        fallbackInitial: item.trackName.first, artworkURL: item.artworkURL)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.trackName)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Text(item.developer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let installed {
                    Text(installed.version.isEmpty ? "已安装" : "已安装 \(installed.version)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tint)
                } else if let version = item.version, !version.isEmpty {
                    Text("商店版 \(version)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    @MainActor
    private func search(_ request: Search) async {
        response = nil
        guard !request.term.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(350))
            var found = [StoreSearchItem]()
            for country in request.region.countries {
                try Task.checkCancellation()
                found = try await fetchStoreSearch(request.term, country: country)
                if !found.isEmpty { break }
            }
            try Task.checkCancellation()
            response = (request, found, nil)
            appendLog("App Store 搜索：\(found.count) 个结果")
        } catch {
            guard !Task.isCancelled else { return }
            response = (request, [], error.localizedDescription)
            appendLog("App Store 搜索失败：\(error.localizedDescription)")
        }
    }

    private func fetchStoreSearch(_ text: String, country: String) async throws -> [StoreSearchItem] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: text),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "media", value: "software"),
            URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "limit", value: "25"),
        ]
        guard let url = components.url else { throw VersionError.noHistory }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw VersionError.badHTTP(http.statusCode)
        }
        return try JSONDecoder().decode(StoreSearchResponse.self, from: data).results ?? []
    }
}
