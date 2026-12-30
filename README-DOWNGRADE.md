# AppDowngrade（Terminus + SpringBoard StoreKitUI）

独立 iOS App，使用 [Terminus](https://github.com/Revealer-team/Terminus) 的 42 位内核读写 + RemoteCall，在 SpringBoard 里调用 StoreKitUI 的购买通道，实现 **App Store 应用的原地旧版重装**。

目标形态：不卸载应用、不删除数据容器，走 App Store 正常下载/安装链路；版本列表来自 `https://iosdump.apdoilaan.work/history/{trackId}`。

## 当前状态

- 已在 iPhone 18 Pro Max（`iPhone19,7` / iOS 27.0.1 `24A446`）上验证 Terminus 内核读写就绪：ANE subtype 11、socket carrier、`KRW ready`。
- App 的 Xcode 工程（`demo/Demo.xcodeproj`，target `Demo`，bundle `com.yg.appdowngrade`）已编译通过。
- 已生成未签名 IPA：`dist/AppDowngrade-unsigned.ipa`（v1.5 / build 6，内含本机 `24A446` kernelcache）。
- App 已由用户自行签名安装并打开。
- 实测 App Store 降级链路已走通：高德地图从 17.06.1 降到旧版（17.2.0 / 17.2.2），应用可正常启动；未做数据容器快照对比。
- 本地 `LSApplicationWorkspace allInstalledApplications` 在普通自签进程里返回空，因此应用列表改为在 SpringBoard 里调用 LSApplicationWorkspace，再写回 App 文档目录/通用粘贴板。
- 第一次 SpringBoard 应用列表调用把 Duo RemoteCall 留在 unsafe worker 状态（界面提示需要重启）；已重启设备。
- 第二次（去掉 applicationType 后）定位到崩溃点：最终 `NSString stringWithFormat:` 远程调用未返回，异常码 `0xdac11a30`。现在已去掉该调用：
  - 优先在 SpringBoard 内分别把 bundle / name / version 三个列表写入 App 文档目录下的 `springboard_apps.bundle`、`.name`、`.version`；
  - 文件写失败时，用 `NSMutableString appendString:` 拼出带 `APPDG1` 标记的串，写通用粘贴板，由 App 读取；
  - 全程不再远程调用 `stringWithFormat:`。
- 降级路径新增 `respondsToSelector:` / `instancesRespondToSelector:` 预检，避免私有方法缺失时把 SpringBoard 挂进异常。
- 增加了文件日志 `Documents/appdowngrade.log`。
- v1.1 新增：
  - App 启动/回前台自动初始化 Terminus，不再需要手动点“初始化”；
  - 应用列表默认过滤掉系统项（可切换显示系统应用），异步通过 iTunes artwork 加载真实图标，带本地缓存；
  - 版本提交后显示下载/安装进度：优先读取本进程 `LSApplicationProxy.installProgress`，不可用时回退为 SpringBoard 内的 `installProgress` 查询；
  - 跨设备补强：没有内置本机 kernelcache 时会自动下载与当前设备/build 精确匹配的缓存；也支持从 Files 手动导入对应 kernelcache。
- v1.2 的 ASDPurchaseManager 静默路径在 arm64e 上构造的 block handler 未按 PAC 签名，`startPurchase` 期间触发二次异常并把 Duo worker 留在 unsafe 状态，之后所有调用都提示“reboot required”。该路径已停用。
- v1.3 改回 StoreKitUI，但给 buyParams 加 `hasBeenAuthedForBuy=true&hasConfirmedPaymentSheet=true` 预确认参数，测试能否避开“按两下安装”确认页。需要补齐 v1.2 实验造成的设备重启（已发起 reboot）。

## 安装

```bash
# 用自己的证书对 dist/AppDowngrade-unsigned.ipa 签名，然后安装。
# 包内已包含：
#   kernelcache.iPhone19,7-24A446  (23,847,493 bytes)
# SHA-256:
# 531b70e4c89bbb678244713f2fe4f671715b09c34de7c5274a6c9c6075e21981  AppDowngrade-unsigned.ipa
```

签名普通开发/企业证书即可；App 不使用 `platform-application` 等系统级 entitlement，内核能力来自 Terminus 本身。首次打开如果系统拦截网络，到“设置 → App → AppDowngrade”把无线数据权限打开。

## 使用

1. 打开 App，等待自动初始化完成；回前台也会自动重新初始化。
2. 应用列表来自 SpringBoard 的 `LSApplicationWorkspace`；默认隐藏 `com.apple.*` 系统项，右侧开关可显示全部。图标按需从 App Store artwork 加载并缓存。
3. 在列表里选择目标 App → 进入历史版本 → 选版本 → 确认“原地降级”。
4. 提交成功后版本页会显示下载/安装进度；若系统弹出 App Store 密码验证，需要在该系统弹窗内完成验证。
5. 若换到没有内置 kernelcache 的机型，启动时自动下载精确匹配缓存；下载不成功可在“内核”区选择“导入 kernelcache（其他机型）”，从 Files 选择对应设备的 `.im4p` 文件，App 会按当前型号/build 保存并自动初始化。

版本查询接口响应示例：

```json
{
  "code": 200,
  "total": 207,
  "data": [
    {
      "bundle_version": "8.0.81",
      "external_identifier": 896092910,
      "size": 0,
      "created_at": "2026-12-02 11:40:16"
    }
  ]
}
```

`external_identifier` 作为 `appExtVrsId` 写入 buyParams，传给 StoreKitUI。

## 关键实现

- `demo/app/remotecall/duo_milestone.m`
  - 新增 `krw_duo_downgrade_app(adamId, versionId, logger, error)`。
  - 新增 `krw_duo_fetch_app_list(destinationPath, logger, error)`：在 SpringBoard 里调用 `LSApplicationWorkspace`，把 bundleIdentifier / localizedName / shortVersionString 打包成 `APPDG1` 标记的字符串，优先写回 App 文档目录的 `springboard_apps.dat`，写不进去时退回通用粘贴板。
  - 在 SpringBoard 里通过 RemoteCall：`dlopen(StoreKitUI)` → 找到 `SKUIItemOffer` / `SKUIItem` / `SKUIItemStateCenter` / `SKUIClientContext` → 构造对象、KVC 写 `_versionIdentifier` → `_newPurchasesWithItems:` → `_performPurchases:hasBundlePurchase:withClientContext:completionBlock:`。
  - 购买 block 传 nil；这是 AppStore++/Cyanide 兼容路径。
- `demo/app/demo_run.m`
  - 新增持久内核会话与 worker 管理：`DGKernelInit`、`DGKernelDeinit`、`DGTestRemoteCall`、`DGStartDowngrade`。
  - 新增 `DGInstalledAppsFromSpringBoard`：触发 SpringBoard 应用列表、读取回传文件/粘贴板并解析。
  - 保留 `DGInstalledApps` 本地快速查询作为回退。
- `demo/app/content_view.swift`
  - SwiftUI：内核状态、应用列表、版本选择、确认、日志。
- `demo/app/bridging_header.h`
  - 暴露给 Swift 的 C 接口。
- `demo/app/info.plist` / `demo/Demo.xcodeproj`
  - 显示名 `AppDowngrade`，bundle ID `com.yg.appdowngrade`。

## 重新编译

```bash
cd AppDowngrade/demo
xcodebuild -project Demo.xcodeproj -scheme Demo \
  -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath ../build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='' \
  OTHER_SWIFT_FLAGS='-disable-sandbox' \
  build
```

`-disable-sandbox` 用于规避当前工作区沙箱下 `swift-plugin-server` 的 `sandbox-exec` 失败（SwiftUI 宏）。

编译后把 `artifacts/kernelcache.iPhone19,7-24A446` 拷进 `Demo.app` 根目录，再打包：

```bash
APP=build/Build/Products/Release-iphoneos/Demo.app
cp artifacts/kernelcache.iPhone19,7-24A446 \
   "$APP/kernelcache.iPhone19,7-24A446"

mkdir -p /tmp/ipa/Payload
cp -R "$APP" /tmp/ipa/Payload/AppDowngrade.app
(cd /tmp/ipa && zip -qr AppDowngrade.ipa Payload)
```

## 注意

- 当前已实现并验证的是 42 位 Duo RemoteCall 路径（iPhone19,7 / 24A446 及同路径的 42 位 Terminus 设备）。39 位 Legacy RemoteCall 的“列应用/降级”接入仍未移植。
- Terminus 支持 iOS 27.0–27.2.1；27.3 beta 1 修复了漏洞。
- kernelcache 只对应本机 `iPhone19,7 / 24A446`；换设备/系统版本需要替换同名文件。
- 列表是否完整取决于 `LSApplicationWorkspace` 在普通自签 App 下的权限表现；若返回空，需要后续加 Terminus 内核文件访问/列表补丁。
- 版本下载依赖设备当前登录的 App Store 账号与 Apple 服务端；Apple 服务端校验变化会影响成功率。
- 原地覆盖是否保留数据要以实际目标 App 的版本兼容性为准，建议先在小应用上验证。

## 许可与致谢

- Terminus：GPL-3.0（含 Dopamine 例外条款），Revealer Project / 0xjohnny 等。
- 降级调用链参考 AppDumpPro（AGPL-3.0）与 AppStore++/MuffinStore 的 StoreKitUI 实现。
- 版本历史接口由用户提供：`iosdump.apdoilaan.work`。

## 内核会话安全补丁（build 44 / v1.19）

从 Facet（`huami1314/Facet`，commit `ff3ae31`，GPL-3.0-only）的
`Sources/Terminus` 移植了 Terminus 安全补丁，并在 App 侧补了一层必要的外层 arm hold：

- **socket carrier park（Facet 本地补丁）**：`sources/krw/krw_socket.m` /
  `krw_internal.h` / `krw_private.h` / `krw_private.m`。
  fake receive queue 只在公开读写操作期间 arm，操作退出时 park（恢复原始 6 个
  queue words、byte count 清零）；新增可嵌套的 `beginSocketArmHold/endSocketArmHold`
  与 `krw_socket_arm_hold_begin/end` 包装，`pageAlias`/`scratchAddress`
  保留以便重新 arm。
- **外层 arm hold（App 侧适配）**：`demo/app/demo_run.m` 的 `DGWorkerOperation`
  在整次 RemoteCall 操作期间持有一次 arm hold。原因是 RC 流程中主会话会在注入阶段结束后
  `RCReadSessionEnd`，后续每个 state-reply 只有局部嵌套会话；间隙中的读写会逐次
  arm/park，而每次 arm 里的 ANE max 写都会排一个 1.5s 延迟的 unload ticket，
  导致下一次 transport quiesce 固定等待 1.5s、偶尔卡住。外层 hold 让嵌套计数始终 ≥1，
  操作结束时才 park。`demo/app/remotecall/duo_milestone.m`、`duo_worker_io.m`
  中对应移植了 RC 读会话的 arm hold 接入。
- **KASLR 内存余量（Facet 本地补丁 + 上游 #60 `413245e`）**：
  `sources/kaslr/kaslr_slide.c` 改为 `SQ_APP_MARGIN_MIN 384MB / SQ_APP_MARGIN_HIGH 1536MB`、
  `SQ_HOLD_MAX 5GB`、应急释放最多 16 chunks。iPhone19,7 实测从
  “6536MB 可用时扣住 6144MB” 变为 “4976MB held，保留 1536MB headroom”。
- **ANE 编译产物清理（Facet 本地补丁）**：`sources/krw/transport.m` 的
  `KRWPurgeCompiledModel` 在 model unload 后用 `_ANEClient` 的
  `purgeCompiledModel:options:qos:error:` / `purgeCompiledModel:` 清理 aned
  DataVault 中的孤儿 `.hwx`（selector 缺失或异常时 no-op）。
- **partial 的 HTTP Range 探测**（`third_party/partial/src/partial.m`）：HEAD 缺少
  `Accept-Ranges` 时用 1 字节 Range 实测，兼容不返回该响应头的 CDN。

验证（build 44，iPhone 19,7 / 27.0.1 24A446）：冷启动 init 9.1s；同 boot 重新 init
7.8s；SpringBoard app-list 3.4–3.9s；切后台同一秒 `krw_deinit ok=YES`；
**SIGKILL 掉内核会话活跃（已 park）的 App 后设备不重启、无新 panic 日志，uptime 连续**。

许可：Facet 为 GPL-3.0-only，Terminus 为 GPL-3.0（含例外条款）；上述移植代码随工程
按 GPL-3.0 分发。

## 内核指针 tag 策略（build 54，iPad16,3 修复）

iPad16,3（iPad Pro 11" M4，iPadOS 27.0.1 24A446）能完成 KASLR 与 ANE 初始化，但在
socket carrier 安装阶段 panic（`Kernel data abort`，`far` 为带 tag 的内核指针）。
原因：**没有硬件 MTE 的部件**上，内核指针 `bits 59:56` 只是软件 allocator tag，
CPU 不校验，但带 tag 的内核地址在 socket carrier 走 copyin/copyout 时会被内核
`access_ok()` 拒绝（先表现为 ANE bulk read data abort，之后 socket 读取 EFAULT）；
有硬件 MTE 的部件（A19 Pro 及以后，如 iPhone19,7）必须保留该 tag，否则可能触发
tag-check fault。

修复（沿用 Facet `Sources/Core/FacetKRWFile.m` 的 `FacetHasHardwareMTE()`）：
`sources/krw/krw_util.m` 的 `KRWKernelPointersCarryMTETags()` 读
`hw.optional.arm.FEAT_MTE`（sysctl 失败按 0 处理），YES 保留 tag、NO 剥离 tag。
在以下位置按它分流：

- `sources/krw/krw_socket.m` 的 setup `readPointer`（`SocketPreflightPointer` vs `SocketCanonicalPointer`）
- `demo/app/demo_target.m` 的 `RCPointerForAccess` / `RCDecodeSMRPointer`
- `demo/app/remotecall/duo_milestone.m` 的 `RCPointerForAccess` / `RCDecodeSMRPointer`
- `demo/app/remotecall/duo_worker_io.m` 的 `RCIOPointerForAccess`

39-bit（classic VA）路径直接使用 canonical 地址、不参与 tag 逻辑。同时
`demo/app/demo_target.m` 让 39/42 位都走 Duo RemoteCall 目标（`thread_rop_pid =
0x1d0`、`thread_jop_pid = 0x1d8`、target 固定 `RCDemoTargetDuo`，来自 Facet）。

验证（build 54）：iPad16,3 同 boot init 7.8s、app-list 271 个 2.9s；iPhone19,7
同 boot init 7.9s、app-list 322 个 3.3s；两台设备均无 panic / 无 unsafe。

## 1.5s RemoteCall 启动等待优化（build 55）

此前每次 RemoteCall（以及每次 socket arm）开头有一次约 1.5s 的
`RC QUIESCE took ... label=pre-tro` / `KRW drain waited`：socket setup 与 re-arm 的
`write64MaxAtAddress` 会 load 一个 ANE model，其 unload ticket 默认 `KRWUnloadDelayNS`
= 1500ms 延迟，下一次 transport quiesce 的 `drainPendingUnloads` 要等它完成。

修复：在 `sources/krw/krw_socket.m` 的 setup（`openStableSocketCarrierWithError`）
与 `armSocketQueueWithError` 两处 `write64MaxAtAddress` 改为取回 `loadResult`，在
队列安装、marker 读回确认写入已可见后调用
`[_transport acknowledgeObservedLoadResult:error:]`，走
`krw_bulk.m` 已有的立即 unload 路径（失败时仍由原 1.5s 延迟 unload 兜底）。

实测 build 55：iPad16,3 同 boot init 6.4s（原 7.8s）、app-list 1.4s（原 2.9s）；
iPhone19,7 同 boot init 6.4s（原 7.9s）、app-list 1.3s（原 3.3s）；均无 quiesce 等待、
无 unsafe。

## IPA 瘦身（build 58）

参考 Facet：不在 App 内嵌 kernelcache。原 IPA 25.5MB 中 kernelcache
（kernelcache.iPhone19,7-24A446）占 23.8MB，去掉后 app bundle 3.8MB、IPA 1.7MB。
运行时 `krw.m` 按 `hw.machine` + `kern.osversion` 走缓存/自动下载
（`libgrabkernel2` 的 `grab_kernelcache_for`），也可在 设置 → 导入 kernelcache 手动导入；
首次安装后首次初始化需要联网下载一次（约 24MB），之后用 `Library/Caches/Kernelcaches`
缓存。注意不要再用旧的签名脚本把 artifacts/kernelcache 拷回 app bundle。
