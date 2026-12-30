# 本机账号原包备份接入结果

状态：原型已实现并完成隔离检查，**未接入主工程，未完成实际备份功能**。

当前主程序目标是 arm64e。固定 ipatool 的 Go C archive 只能生成 arm64，普通静态链接到 arm64e 失败；独立纯 C arm64 动态库也不能通过普通 arm64e 链接。没有改主工程架构、忽略 CPU 子类型检查、修改二进制架构标记或接入现有系统进程注入。

原型使用自己的账号授权与钥匙串、精确历史版本 ID、独立下载和原包校验。下载流程没有安装调用。Swift 下载状态测试通过，覆盖账号验证挑战、许可拒绝、返回路径归属、操作互斥、按操作 ID 取消以及临时文件清理。测试使用合成 IPA 和替身服务，命令为 `bash tools/store_backup/test-client.sh`。

登录页面原型通过 iOS arm64e 类型检查与 Catalyst 编译，隔离预览只检查了登录表单、密码遮罩和按钮状态。真实 Go archive 已编译且 arm64 最小程序链接通过；这些结果不能代替真实账号登录或 iPhone 下载验收。

当前 `demo/app/original_ipa_view.swift` 已恢复到修改前，工程文件和原有降级实现未变。未接入的 Swift/Objective-C 原型保存在 `prototype/`，不参与应用构建。没有生成新的 IPA、安装到设备、登录真实账号或修改服务器。

固定依赖、许可证、构建与链接日志位置见 [DEPENDENCIES.md](DEPENDENCIES.md)。
