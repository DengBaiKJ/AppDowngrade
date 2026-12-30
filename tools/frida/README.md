# Frida 调试 MuffinStore / App Store 降级链路

目标：在越狱机上观察 MuffinStore 到底怎么把“降级安装”请求送到系统，以及它是否也会卡在
`LSApplicationWorkspace installApplication`。

## 设备

- 越狱机：iPhone15,2（iPhone 14 Pro 硬件），iOS 16.3.1，UDID `00008120-001C4CC10160201E`
  - 已装 Sileo、TrollStore，已有 frida-server（PID 见 `frida-ps`）
  - 系统进程：`SpringBoard`、`appstored`、`itunesstored`
- 目标机（非本调试）：iPhone 18 Pro Max，iOS 27.0.1，AppDowngrade 在这里

## 需要先在越狱机装 MuffinStore

MuffinStore 是 TrollStore / 越狱专用的，release 提供 `.tipa`：
<https://github.com/mineek/MuffinStore/releases>

用 TrollStore 打开 `.tipa` 安装（或 Sileo 装 deb），bundle id 是 `dev.mineek.muffinstore`。
装好后不用手动打开；下面用 `frida -f` 自己 spawn。

## 跑法

UDID 简写：

```bash
UDID=00008120-001C4CC10160201E
FRIDA=/Users/jinjin/Library/Python/3.9/bin/frida
```

### 1. 客户端侧：hook MuffinStore 里的 StoreKitUI

```bash
$FRIDA -D $UDID -f dev.mineek.muffinstore -l tools/frida/mfs_trace.js
```

或不 spawn、附加到已在前台的 MuffinStore：

```bash
$FRIDA -D $UDID -n MuffinStore -l tools/frida/mfs_trace.js
```

然后在手机上用 MuffinStore 输入 App Store 链接 / versionId 发起“下载”。客户端会打印：

- `SKUIItemOffer.lookup` 和 `buyParams`
- `SKUIItem.setValue`（`_itemOffer` / `_itemKindString` / `_versionIdentifier`）
- `SKUIItemStateCenter._newPurchasesWithItems` 的输入与返回
- `SKUIItemStateCenter._performPurchases ...` 是否被调用、传入的 purchases 与 completionBlock

### 2. 守护进程侧：另开终端，attach appstored

先拿 PID：

```bash
frida-ps -D $UDID | grep -E "appstored|itunesstored|SpringBoard"
```

```bash
APPSTORED_PID=$(frida-ps -D $UDID | awk '/ appstored$/{print $1}')
$FRIDA -D $UDID -p "$APPSTORED_PID" -l tools/frida/asd_trace.js
```

会打印：

- `ASDPurchaseManager.startPurchase:withResultHandler:` / `processPurchase:...`
  以及 `ASDPurchase` 的 `itemID`、`bundleID`、`buyParameters`、`isUpdate`、
  `isRedownload`、`createsJobs`、`purchaseID`、`clientID`、`purchaserDSID`
- `PurchaseService.startPurchase:withReplyHandler:`
- `PurchaseService.notifyDialogCompleteForPurchaseID:...`（出现=弹了确认对话框）
- `LSApplicationWorkspace.installApplication:withOptions:error:` 的入参、返回值、NSError

`itunesstored` 里也可以 attach 同一脚本，但 iOS 16.3.1 实测它只有
`LSApplicationWorkspace`，没有 `ASDPurchaseManager`/`PurchaseService`，其余会 SKIP。

如果不想一直占着终端看输出，可以加 `-o trace.log -q`：

```bash
$FRIDA -D $UDID -f dev.mineek.muffinstore -l tools/frida/mfs_trace.js -o mfs.log -q
```

### 3. 自动点手机

越狱机也能用 pymobiledevice3 的 CoreDevice HID 驱动（和主项目里同一套）：

```bash
cd /Users/jinjin/Documents/deepseek-harness/default-workspace
. .venv-pmd3/bin/activate
python -m pymobiledevice3 developer core-device hid tap 0.5 0.5 --udid $UDID
```

坐标要先 `xcrun devicectl device capture screenshot` 看当前越狱机界面再定。

## 怎么读结果

| 现象 | 含义 |
| --- | --- |
| 客户端 `_performPurchases` 被调用，daemon `ASDPurchaseManager.startPurchase` 收到 purchase | 请求正常进入系统 |
| `buyParameters` 里 `appExtVrsId` 是目标旧版本、`trolled=1`、`installed=0` | 参数和我们现在构造的一致（我们已实测一致） |
| `PurchaseService.notifyDialogComplete...` 出现 | 流程里仍有确认对话框（侧键/双击/Face ID） |
| 根本没出现 `LSApplicationWorkspace installApplication`，只有 `ASDPurchase...` | 安装由 App Store/ASD 内部任务完成，不走我们卡住的 LS 入口 —— 那我们应改走购买流而不是本地 installApplication |
| 出现 `LSApplicationWorkspace installApplication => BOOL=0` 且有 NSError | 看 NSError domain/code，就是我们现在缺的诊断 |
| 出现 `installApplication => BOOL=1` | MuffinStore 的进程上下文/entitlement 让同一 API 成功了，对比它的 entitlement 和传入 options |

## 背景结论（已从源码核实）

- MuffinStore 的 buyParams：
  `productType=C&price=0&salableAdamId=<id>&pricingParameters=pricingParameter[&appExtVrsId=<ver>]&clientBuyId=1&installed=0&trolled=1`
- 我们的 AppDowngrade 在 `RCDuoRunDowngrade` 里已经是同一套参数，还多了
  `hasBeenAuthedForBuy=true&hasConfirmedPaymentSheet=true`；ASD 路径用 `pricingParameters=STDRDL`。
- MuffinStore 的 `entitlements.plist` 需要 `platform-application`、`com.apple.private.security.no-sandbox`、
  `com.apple.itunesstored.private` 等 —— 只有 TrollStore / 越狱能给；非越狱 App 拿不到，但 SpringBoard RemoteCall 可以模拟调用。
- MuffinStore README：由 App Store 负责真正的下载和安装（不是 App 自己调 `LSApplicationWorkspace installApplication`）。
