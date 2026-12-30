<p align="center">
  <img src="../demo/app/Assets.xcassets/WelcomeAppIcon.imageset/WelcomeAppIcon.png" width="88" height="88" alt="软件降级应用图标">
</p>

<h1 align="center">AppDowngrade · 软件降级</h1>

<p align="center">一款 iOS 应用版本管理工具，支持历史版本查询、对比与降级。</p>

<p align="center">
  <kbd>iOS</kbd> &nbsp; <kbd>SwiftUI</kbd> &nbsp; <kbd>免费开源</kbd> &nbsp; <a href="../LICENSE.txt"><kbd>GPL-3.0</kbd></a>
</p>

<p align="center">
  <a href="#preview">界面预览</a> ·
  <a href="#compatibility">兼容性</a> ·
  <a href="#faq">常见问题</a> ·
  <a href="#community">交流反馈</a>
</p>

## ✨ 功能特性

- **查找本机应用**　支持名称、拼音、首字母和 Bundle ID 搜索。常用应用可以收藏置顶。
- **查找未装应用**　在 App Store 搜索应用并查看历史版本，支持切换商店地区和查看最近搜索。
- **按时间找版本**　历史版本按主版本号分组。只记得更新月份？输入 `2026-11` 就能筛出当月记录。
- **对比新旧版本**　快速定位已安装版本，在确认页核对目标版本、日期和包体大小。

<a name="preview"></a>

## 📸 界面预览

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/home-dark.png">
    <img src="images/home-light.png" width="24%" alt="首页，收藏的应用置顶显示">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/versions-dark.png">
    <img src="images/versions-light.png" width="24%" alt="版本列表，分别标出最新版本和已安装版本">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/confirm-dark.png">
    <img src="images/confirm-light.png" width="24%" alt="确认页，当前版本 3.2.1 与目标版本 3.2.0 并排显示">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/settings-dark.png">
    <img src="images/settings-light.png" width="24%" alt="设置页，包含应用筛选、关于我们、项目信息和调试与日志">
  </picture>
</p>

<p align="center"><sub>应用首页　·　版本列表　·　安装确认　·　设置<br>使用示例数据渲染，支持浅色和深色外观。</sub></p>

<a name="compatibility"></a>

## 📱 兼容性

| 项目 | 说明 |
| --- | --- |
| 系统与设备 | 当前工程的最低部署版本为 **iOS 27.0**。实际支持情况取决于机型和系统构建版本。 |
| 商店地区 | 支持自动选择，也可手动选择中国大陆、中国香港、中国台湾、美国或日本。 |
| 历史版本 | 版本记录来自 iOSdump。能否安装取决于商店地区、账号授权和该版本是否仍可用。 |

> [!WARNING]
> **请先备份重要数据。** 降级会覆盖当前版本，旧版应用可能无法读取新版保存的数据。
>
> 有用户反馈整机无响应，需要手动强制重启。原因尚未确认。

## 📝 更新日志

**1.19** · 构建 135

- 选中目标版本后直接打开确认页，省去中间的「安装」菜单。弹窗高度随内容调整。
- 同一版本号有多个构建时，列表会显示各自的版本 ID，方便区分。
- 设备检查失败后才显示「设备暂未就绪」，返回首页时不再显示无法核实的安装进度。

<a name="faq"></a>

## ❓ 常见问题

<details>
<summary><strong>为什么列表里有几个相同的版本号？</strong></summary>

开发者可能为同一版本号上传多个构建。「同版本」表示版本号和本机一致，具体构建仍需用版本 ID 区分。长按记录可复制版本 ID 或完整时间。

</details>

<details>
<summary><strong>「最新」和商店版本为什么不同？</strong></summary>

「最新」指历史版本接口返回的第一条记录。不同地区的上架时间和历史记录的更新时间可能不同。

</details>

<details>
<summary><strong>能只保存历史版本的 IPA 吗？</strong></summary>

目前不支持将历史版本单独保存为本地 IPA 文件。

</details>

<details>
<summary><strong>搜索时会发送哪些信息？日志里有什么？</strong></summary>

App Store 搜索会向 Apple 发送关键词和商店地区。查询历史版本时会向 iOSdump 发送应用的 App Store ID。本机最多保留 8 条最近搜索，可在搜索页清空。

导出的日志包含历史记录、设备型号和系统版本。公开分享前请检查内容，移除个人信息。

</details>

<a name="community"></a>

## 💬 交流反馈

| 渠道 | 入口 |
| --- | --- |
| Telegram 频道 | [为爱发电](https://t.me/fadianios) |
| QQ 群聊 | 设置 → 关于我们 → 加入群聊 |
| GitHub Issues | [反馈问题或提出建议](https://github.com/DengBaiKJ/AppDowngrade/issues) |

反馈时请写明**机型、iOS 版本、AppDowngrade 版本、目标应用和复现步骤**。在「设置 → 调试与日志」中可以搜索并复制相关片段，也可以导出日志文件。

## ❤️ 特别鸣谢

- **[iOSdump](https://t.me/iosdumpzzz)** 提供应用历史版本数据。
- **DeepSeek** 提供技术支持。
- 感谢 **Terminus** 项目的开发者和贡献者，感谢每一位参与测试、反馈问题的用户。

项目采用 [GNU GPL v3](../LICENSE.txt) 许可证。上游项目的[贡献者署名](../readme.md#credits)和[许可例外](../readme.md#license)见原始说明。

---

<p align="center"><strong>完全免费，主打为爱发电 ❤️</strong></p>
