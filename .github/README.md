<p align="center">
  <img src="../demo/app/Assets.xcassets/WelcomeAppIcon.imageset/WelcomeAppIcon.png" width="88" height="88" alt="软件降级应用图标">
</p>

<h1 align="center">AppDowngrade · 软件降级</h1>

<p align="center">
  将 App Store 应用降级到指定版本，或直接安装旧版应用。<br>
  <sub>本软件完全由 <strong>DeepSeek</strong> 驱动。</sub>
</p>

<p align="center">
  <kbd>iOS 27.0–27.2.1</kbd> &nbsp; <kbd>SwiftUI</kbd> &nbsp; <kbd>免费开源</kbd> &nbsp; <a href="../LICENSE.txt"><kbd>GPL-3.0</kbd></a>
</p>

<p align="center">
  <a href="#preview">界面预览</a> ·
  <a href="#compatibility">兼容性</a> ·
  <a href="#faq">常见问题</a> ·
  <a href="#community">交流反馈</a>
</p>

## ✨ 功能特性

- **应用降级**　将已安装的应用回退到指定旧版，例如从 `3.2.1` 降到 `3.2.0`。
- **旧版安装**　从 App Store 搜索未安装的应用，直接选择旧版安装，无需先装最新版。
- **版本筛选**　按主版本分组，可按版本号或日期筛选，也能一键定位已安装版本。
- **降级确认**　安装前并排对比当前版本与目标版本，核对日期和包体大小。

<a name="preview"></a>

## 📸 界面预览

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/home-dark.png">
    <img src="images/home-light.png" width="32%" alt="首页，查看本机应用及已安装版本">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/versions-dark.png">
    <img src="images/versions-light.png" width="32%" alt="版本列表，分别标出最新版本和已安装版本">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/confirm-dark.png">
    <img src="images/confirm-light.png" width="32%" alt="降级确认，当前版本 3.2.1 与目标版本 3.2.0 并排显示">
  </picture>
</p>

<p align="center"><sub>应用首页　·　版本列表　·　降级确认<br>使用示例数据渲染，支持浅色和深色外观。</sub></p>

<a name="compatibility"></a>

## 📱 兼容性

| 项目 | 说明 |
| --- | --- |
| 支持系统 | **iOS 27.0–27.2.1** |
| 支持设备 | 仅限 **Terminus** 已适配的机型和系统构建版本。 |
| 商店地区 | 支持自动选择，也可手动选择中国大陆、中国香港、中国台湾、美国或日本。 |
| 历史版本 | 版本记录来自 iOSdump。能否安装取决于商店地区、账号授权和该版本是否仍可用。 |

> [!WARNING]
> **请先备份重要数据**。如因使用本软件造成不可挽回的损失，由用户自行承担。

## 📝 更新日志

**1.0.1** · 构建 136

- 选中目标版本后直接打开确认页，省去中间的「安装」菜单。弹窗高度随内容调整。
- 同一版本号有多个构建时，列表会显示各自的版本 ID，方便区分。
- 设备检查失败后才显示「设备暂未就绪」，返回首页时不再显示无法核实的安装进度。

<a name="faq"></a>

## ❓ 常见问题

<details>
<summary><strong>首页提示「设备暂未就绪」怎么办？</strong></summary>

这表示设备检查未通过。点「查看原因」可以看到具体错误、设备型号和系统版本，也可以从详情页导出日志。

</details>

<details>
<summary><strong>为什么找不到想降级的版本？</strong></summary>

先清空版本搜索框，展开对应的主版本分组，再点右上角刷新。如果列表里仍然没有，可能是版本接口尚未收录该版本。

</details>

<details>
<summary><strong>返回首页后没有进度条，怎么确认降级成功？</strong></summary>

首页不显示安装进度。等系统完成安装后，在「本机应用」列表下拉刷新，查看应用右侧的版本号是否已变为目标版本。

</details>

<a name="community"></a>

## 💬 交流反馈

[Telegram 频道 · 为爱发电](https://t.me/fadianios)　·　[GitHub Issues · 反馈问题](https://github.com/DengBaiKJ/AppDowngrade/issues)

反馈时请写明**机型、iOS 版本、AppDowngrade 版本、目标应用和复现步骤**。

可在「设置 → 调试与日志」中复制相关片段或导出日志。完整日志包含设备型号、系统版本和历史记录，公开分享前请移除个人信息。

## ❤️ 特别鸣谢

- **[iOSdump](https://t.me/iosdumpzzz)** 提供应用历史版本数据。
- 感谢 **Terminus** 项目的开发者和贡献者，感谢每一位参与测试、反馈问题的用户。

项目采用 [GNU GPL v3](../LICENSE.txt) 许可证。上游项目的[贡献者署名](../readme.md#credits)和[许可例外](../readme.md#license)见原始说明。

---

<p align="center"><strong>完全免费，主打为爱发电 ❤️</strong></p>
